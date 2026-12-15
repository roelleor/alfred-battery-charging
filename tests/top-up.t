use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use FindBin;
use POSIX qw(tzset);
use Time::Local qw(timelocal);

$ENV{TZ} = 'Europe/Amsterdam';
tzset();
$ENV{HOME} = tempdir(CLEANUP => 1);
require "$FindBin::Bin/../workflow/top-up.pl";

my $now = timelocal(0, 15, 15, 15, 11, 2026);
for my $query ('1730', '17:30', ' 17:30 ') {
    my $item = preview($query, $now);
    is $item->{arg}, $now + 135 * 60, "$query passes the exact previewed deadline";
    like $item->{subtitle}, qr/2h 15m/, 'duration preview';
}
is preview('17', $now)->{arg}, $now + 105 * 60, 'whole hours';
like preview('8', $now)->{title}, qr/08:00 tomorrow/, 'passed hours roll to tomorrow';
is preview('830', $now)->{arg}, $now + (17 * 60 + 15) * 60, 'three digits';
is preview('00', $now)->{arg}, $now + 525 * 60, 'midnight';
for my $query ('', '24', '2400', '17:6', '1260', '9pm', 'for 2h', '12:00:00') {
    ok !preview($query, $now)->{valid}, "reject [$query]";
}
ok !preview('02:30', timelocal(0, 0, 1, 29, 2, 2026))->{valid}, 'skip missing spring hour';
my $year_end = timelocal(0, 55, 23, 31, 11, 2026);
is preview('0:15', $year_end)->{arg}, $year_end + 1200, 'next calendar year';

ok !preview('17', $now, 'Mode: 0, limit: 100,')->{valid}, 'cannot restore an absent limit';
like preview('17', $now, 'Mode: 1, limit: 85,')->{subtitle}, qr/85%/, 'preview saved limit';

my (@calls, @registrations);
my ($loaded, $reject_job, $reject_charge, $reject_start, $starts);
my $label = 'com.roelbousardt.alfred.batterycharging.timer';
my $plist = "$ENV{HOME}/Library/LaunchAgents/$label.plist";
{
    no warnings qw(redefine once);
    *main::charge = sub {
        push @calls, join(' ', @_);
        return !$reject_charge;
    };
    *main::registered = sub { return $loaded };
    *main::launchctl = sub {
        my ($action, $target, $file) = @_;
        if ($action eq 'kickstart') {
            die "unexpected start" unless $loaded && $target eq "gui/$</$label" && defined read_deadline();
            ++$starts;
            return !$reject_start;
        }
        push @registrations, join(' ', @_);
        if ($action eq 'bootstrap') {
            return 0 if $reject_job;
            die 'unexpected agent' unless $file eq $plist;
            $loaded = 1;
        } elsif ($target eq "gui/$</$label") {
            $loaded = 0;
        }
        return 1;
    };
}

sub output {
    my $result = '';
    open my $stream, '>', \$result or die $!;
    local *STDOUT = $stream;
    run(@_);
    return $result;
}

my $end = (int(time / 60) + 60) * 60;
is output('deadline'), '', 'no deadline before first use';
ok !-e $plist, 'reading status does not install an agent';
$reject_job = 1;
eval { output('until', $end) };
like $@, qr/Could not register/, 'failed registration is reported';
is_deeply \@calls, [], 'no battery change after scheduling failure';
is output('deadline'), '', 'no deadline on failed registration';
$reject_job = 0;
@registrations = ();
output('until', $end);
my $agent = decode_json(capture('/usr/bin/plutil', '-convert', 'json', '-o', '-', $plist));
is $agent->{Label}, $label, 'stable agent identifier';
is $agent->{ProgramArguments}[1], 'timer', 'agent waits using the native helper';
my $queue = $agent->{QueueDirectories}[0];
is $agent->{ProgramArguments}[2], $queue, 'helper watches the launchd queue';
ok !exists $agent->{StartCalendarInterval}, 'no per-deadline scheduling in the plist';
is_deeply \@registrations, ["bootstrap gui/$< $plist"], 'one registration';
is $starts, 1, 'start the agent explicitly after publishing the deadline';
my $inode = (stat $plist)[1];
is output('deadline'), end_time($end, time), 'status reads saved time';
output('expire', $end);
is_deeply \@calls, ['timed-full'], 'early callback leaves top-up active';
eval { output('uninstall') };
like $@, qr/Cancel the active timer/, 'cannot uninstall during a timer';

output('until', $end + 3600);
is output('deadline'), end_time($end + 3600, time), 'status reads updated time';
is $starts, 2, 'replacement ensures the same agent is running';
$reject_start = 1;
eval { output('until', $end) };
like $@, qr/Could not start the timer agent/, 'agent startup failure is reported';
is read_deadline(), $end + 3600, 'startup failure rolls back the deadline';
is_deeply \@calls, ['timed-full', 'timed-full'], 'no battery change when the agent fails to start';
$reject_start = 0;
$reject_charge = 1;
eval { output('until', $end) };
like $@, qr/Could not start/, 'rejected top-up is reported';
is read_deadline(), $end + 3600, 'keeps the previous deadline on disk';
$reject_charge = 0;
my $past = time - 60;
save_deadline($past);
@calls = ();
output('expire', $past - 60);
is scalar @calls, 0, 'stale callback cannot end the newer top-up';
output('expire', $past);
output('expire', $past);
is_deeply \@calls, ['disable-top-up'], 'overdue callback restores exactly once';
is output('deadline'), '', 'no deadline after expiry';
ok !-e "$queue/deadline", 'the queue empties on expiry';
for my $command ('disable-top-up', 'limit', 'full') {
    output('until', $end);
    @calls = ();
    output($command, $command eq 'limit' ? ('85') : ());
    is output('deadline'), '', "$command clears status";
    ok !-e "$queue/deadline", "$command makes the agent dormant";
    output('expire', $end);
    is_deeply \@calls, [$command eq 'limit' ? 'limit 85' : $command], "$command prevents later expiry";
}
output('until', $end);
$reject_charge = 1;
output('limit', '80');
is output('deadline'), end_time($end, time), 'rejected limit change keeps the timer';
like output('disable-top-up'), qr/Timer cancelled/, 'explicit disable cancels even if macOS refuses';
ok !-e "$queue/deadline", 'failed restore has no pending job after manual disable';
$reject_charge = 0;
eval { output('until', time - 60) };
like $@, qr/Choose a future time/, 'stale preview cannot silently switch to tomorrow';
is_deeply \@registrations, ["bootstrap gui/$< $plist"], 'no registration changes across all timer transitions';
is((stat $plist)[1], $inode, 'agent file never rewritten');
output('uninstall');
ok !$loaded && !-e $plist, 'explicit removal unloads and deletes the idle agent';

my $legacy = "$ENV{HOME}/Library/LaunchAgents/com.roelbousardt.alfred.batterycharging.until.plist";
my $old_label = 'com.roelbousardt.alfred.batterycharging.until.01234567-89AB-CDEF-0123-456789ABCDEF';
open my $pipe, '|-', '/usr/bin/plutil', '-convert', 'xml1', '-o', $legacy, '-' or die $!;
print $pipe encode_json({Label => $old_label, ProgramArguments => ['/usr/bin/perl', 'top-up.pl', 'expire', $old_label, "$end"]});
close $pipe or die $!;
@calls = ();
is output('deadline'), end_time($end, time), 'older timer is still visible';
$reject_job = 1;
eval { output('install') };
ok $@ && -e $legacy, 'failed migration leaves the existing agent in place';
$reject_job = 0;
$reject_start = 1;
eval { output('install') };
ok $@ && -e $legacy && !defined read_deadline(), 'failed startup preserves the original one-off timer';
$reject_start = 0;
output('install');
is read_deadline(), $end, 'migration preserves the exact deadline';
ok !-e $legacy && $loaded, 'only the reusable agent remains';
is $registrations[-1], "bootout gui/$</$old_label", 'retired the old registration';
output('expire', $old_label);
is_deeply \@calls, [], 'migration and obsolete callbacks never change charging';
output('disable-top-up');

for my $mode (1, 3) {
    my $status = decode_json(capture('/usr/bin/perl', "$FindBin::Bin/../workflow/battery-status-result.pl",
        "Mode: $mode, limit: 100, available: 80, 100", '', '17:30 tomorrow'));
    is index($status->{items}[0]{title}, 'active until 17:30 tomorrow') >= 0, $mode == 3,
        "show time only on an active override (mode $mode)";
}

sub menu {
    my ($query, $mode, $deadline) = @_;
    my $setting = "Mode: $mode, limit: " . ($mode == 3 ? 100 : 85) . ", available: 80, 85, 100";
    my $battery = "Now drawing from 'AC Power'\n -InternalBattery-0 (id=123) 90%; charging; 0:36 remaining";
    my $json = capture('/usr/bin/perl', "$FindBin::Bin/../workflow/battery-status-result.pl",
        $setting, $battery, $deadline, $query);
    return decode_json($json)->{items};
}

my $menu = menu('', 3, '11:00');
is scalar @$menu, 4, 'one current status and three commands';
like $menu->[0]{title}, qr/active until 11:00/, 'current timer heads the menu';
like $menu->[0]{subtitle}, qr/Battery 90% .* Charging/, 'battery reading in the menu';
like $menu->[0]{subtitle}, qr/0:36 to full/, 'distinguish the charging estimate from the deadline';
ok !$menu->[0]{valid}, 'status is read-only';
for my $query ('enable', 'disable', 'until', 'until 1730', 'until 25', 'u', 'di') {
    my $items = menu($query, 3, '11:00 tomorrow');
    is scalar @$items, 2, "$query keeps the current status visible";
    like $items->[-1]{title}, qr/active until 11:00 tomorrow/, "$query preserves the existing timer";
    ok !$items->[-1]{valid}, 'status does not dispatch an action';
}
is menu('enable', 3, '11:00')->[0]{arg}, 'full', 'enable still works';
is menu('disable', 3, '11:00')->[0]{arg}, 'disable-top-up', 'disable still works';
is menu('until', 3, '11:00')->[0]{autocomplete}, 'until ', 'selecting Until prompts for a time';
my $proposed = menu('until 1730', 3, '11:00')->[0];
like $proposed->{title}, qr/Until 17:30/, 'proposed deadline is a separate row';
is $proposed->{arg}[0], 'until', 'schedule action';
like $proposed->{arg}[1], qr/^\d{10}$/, 'schedule the previewed time';
ok !menu('until 25', 3, '11:00')->[0]{valid}, 'invalid time cannot overwrite the timer';
like menu('disable', 3, '')->[-1]{title}, qr/active .* No timer/, 'untimed status is explicit';
like menu('enable', 1, '11:00')->[-1]{title}, qr/inactive .* 85%/, 'inactive status shows limit';
unlike menu('enable', 1, '11:00')->[-1]{title}, qr/11:00/, 'no stale deadline on inactive top-up';
done_testing();
