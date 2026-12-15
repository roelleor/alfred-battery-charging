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

my (@calls, %loaded);
my ($reject_job, $reject_charge);
{
    no warnings qw(redefine once);
    *main::charge = sub {
        push @calls, join(' ', @_);
        return !$reject_charge;
    };
    *main::launchctl = sub {
        my ($action, $target) = @_;
        if ($action eq 'bootstrap') {
            return 0 if $reject_job;
            $loaded{current_job()->{Label}} = 1;
        } else {
            $target =~ s{^gui/\d+/}{};
            delete $loaded{$target};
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
output('until', $end);
my $a = current_job();
is_deeply [keys %loaded], [$a->{Label}], 'one job after scheduling';
is output('deadline'), end_time($end, time), 'status reads saved time';
output('expire', $a->{Label});
is_deeply \@calls, ['timed-full'], 'early callback leaves top-up active';

output('until', $end + 3600);
my $b = current_job();
isnt $b->{Label}, $a->{Label}, 'each job has a new identifier';
is_deeply [keys %loaded], [$b->{Label}], 'new time unloads the previous job';
is output('deadline'), end_time($end + 3600, time), 'status reads updated time';
$reject_job = 1;
eval { output('until', $end) };
like $@, qr/Could not start/, 'failed scheduling is reported';
is_deeply current_job(), $b, 'failed scheduling preserves the previous deadline';
is scalar @calls, 2, 'no battery change after scheduling failure';
$reject_job = 0;
$reject_charge = 1;
eval { output('until', $end) };
like $@, qr/Could not start/, 'rejected top-up is reported';
is_deeply [keys %loaded], [$b->{Label}], 'failed replacement unloads only the new timer';
is_deeply current_job(), $b, 'keeps the previous job on disk';
$reject_charge = 0;

$b->{ProgramArguments}[-1] = time - 60;
save_job($b);
@calls = ();
output('expire', $a->{Label});
is scalar @calls, 0, 'stale callback cannot end the newer top-up';
output('expire', $b->{Label});
output('expire', $b->{Label});
is_deeply \@calls, ['disable-top-up'], 'overdue callback restores exactly once';
is output('deadline'), '', 'no deadline after expiry';
is_deeply \%loaded, {}, 'expiry removes job';
for my $command ('disable-top-up', 'limit', 'full') {
    output('until', $end);
    my $job = current_job();
    @calls = ();
    output($command, $command eq 'limit' ? ('85') : ());
    is output('deadline'), '', "$command clears status";
    is_deeply \%loaded, {}, "$command unloads job";
    output('expire', $job->{Label});
    is_deeply \@calls, [$command eq 'limit' ? 'limit 85' : $command], "$command prevents later expiry";
}
output('until', $end);
$reject_charge = 1;
output('limit', '80');
is output('deadline'), end_time($end, time), 'rejected limit change keeps the timer';
like output('disable-top-up'), qr/Timer cancelled/, 'explicit disable cancels even if macOS refuses';
is_deeply \%loaded, {}, 'failed restore has no pending job after manual disable';
$reject_charge = 0;
eval { output('until', time - 60) };
like $@, qr/Choose a future time/, 'stale preview cannot silently switch to tomorrow';
is_deeply \%loaded, {}, 'expired input creates no job';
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
