use strict;
use warnings;
use utf8;
use Cwd qw(abs_path);
use Fcntl qw(:flock);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use JSON::PP qw(encode_json decode_json);
use POSIX qw(strftime);
use Time::Local qw(timelocal);

my $script = abs_path(__FILE__);
my $helper = dirname($script) . '/battery-charge';
my $prefix = 'com.roelbousardt.alfred.batterycharging.until';
my $agents = "$ENV{HOME}/Library/LaunchAgents";
my $plist = "$agents/$prefix.plist";
my $domain = "gui/$<";

sub end_time {
    my ($end, $now) = @_;
    my $clock = strftime('%H:%M', localtime $end);
    return $clock . (strftime('%F', localtime $end) gt strftime('%F', localtime $now)
        ? ' tomorrow' : '');
}

sub preview {
    my ($query, $now, $status) = @_;
    my $hint = {
        title => 'Top Up Until',
        subtitle => 'Enter a time such as 17, 1730 or 17:30',
        valid => JSON::PP::false,
    };
    return $hint unless $query =~ /\A\s*([0-9]{1,2})(?::?([0-9]{2}))?\s*\z/;
    my ($hour, $minute) = ($1, $2 // 0);
    return $hint if $hour > 23 || $minute > 59;

    my ($day, $month, $year) = (localtime $now)[3..5];
    my $end = timelocal(0, $minute, $hour, $day, $month, $year + 1900);
    if ($end <= $now) {
        # Use local noon to find tomorrow even when the clocks change overnight.
        my $noon = timelocal(0, 0, 12, $day, $month, $year + 1900);
        ($day, $month, $year) = (localtime($noon + 86400))[3..5];
        $end = timelocal(0, $minute, $hour, $day, $month, $year + 1900);
    }
    my $title = 'Top Up Until ' . end_time($end, $now);
    if ((localtime $end)[2] != $hour) {
        return { %$hint, subtitle => 'This time does not exist when the clocks change.' };
    }
    if (defined $status && $status =~ /^Mode: 0,/) {
        return { %$hint, title => $title, subtitle => 'Set a charge limit below 100% first so it can be restored.' };
    }
    my $minutes = int(($end - $now + 59) / 60);
    my $duration = join ' ', grep { length } (
        $minutes >= 60 ? int($minutes / 60) . 'h' : '',
        $minutes % 60 ? ($minutes % 60) . 'm' : '',
    );
    my $limit = 'saved limit';
    if (defined $status && $status =~ /^Mode: \d+, limit: (80|85|90|95),/) {
        $limit = "$1% limit";
    }
    return {
        title => $title, subtitle => "$duration remaining · Then restore $limit",
        arg => "$end", valid => JSON::PP::true, icon => { path => 'battery-100.png' },
    };
}

sub capture {
    open my $pipe, '-|', @_ or die "Could not run $_[0].\n";
    local $/;
    my $value = <$pipe>;
    close $pipe or die "Could not read $_[0] output.\n";
    return $value;
}

sub current_job {
    return unless -f $plist;
    return decode_json(capture('/usr/bin/plutil', '-convert', 'json', '-o', '-', $plist));
}

sub save_job {
    my ($job) = @_;
    make_path($agents) unless -d $agents;
    open my $pipe, '|-', '/usr/bin/plutil', '-convert', 'xml1', '-o', "$plist.tmp", '-'
        or die "Could not prepare the top-up timer.\n";
    print $pipe encode_json($job);
    close $pipe && rename("$plist.tmp", $plist)
        or die "Could not save the top-up timer.\n";
}

sub launchctl {
    return system('/bin/launchctl', @_) == 0;
}

sub unload {
    my ($job) = @_;
    return unless $job;
    launchctl('bootout', "$domain/$job->{Label}")
        or warn "The old timer was invalidated but could not be unloaded.\n";
}

sub cancel {
    my ($job) = @_;
    return unless $job;
    # A running job may be terminated by bootout, so invalidate it first.
    unlink $plist or die "Could not remove the top-up timer.\n";
    unload($job);
}

sub charge {
    return system($helper, @_) == 0;
}

sub schedule {
    my ($end, $previous) = @_;
    die "Choose a future time and try again.\n"
        unless $end =~ /\A[0-9]{10}\z/ && $end > time && $end <= time + 25 * 3600;
    my $id = capture('/usr/bin/uuidgen');
    chomp $id;
    my $label = "$prefix.$id";
    my ($minute, $hour, $day, $month) = (localtime $end)[1..4];
    my $job = {
        Label => $label,
        ProgramArguments => ['/usr/bin/perl', $script, 'expire', $label, "$end"],
        StartCalendarInterval => { Month => $month + 1, Day => $day, Hour => $hour, Minute => $minute },
        RunAtLoad => JSON::PP::true,
    };

    # Keep the old job loaded until both scheduling and charging succeed.
    save_job($job);
    my $loaded = launchctl('bootstrap', $domain, $plist);
    if (!$loaded || $end <= time || !charge('timed-full')) {
        if ($previous) {
            save_job($previous);
        } else {
            unlink $plist;
        }
        unload($job) if $loaded;
        die "Could not start the timed top-up.\n";
    }
    unload($previous);
    print 'Top-up active until ' . end_time($end, time) . ".\n";
}

sub run {
    my ($command, $value) = @_;
    if ($command eq 'preview') {
        my $status = eval { capture($helper, 'status') };
        print encode_json({ items => [preview($value // '', time, $status)] }), "\n";
        return;
    }
    # Serialize Alfred actions and launchd callbacks, including callbacks already
    # waiting when a new deadline replaces the previous one.
    open my $lock, '<', $script or die "Could not open the top-up script.\n";
    flock($lock, LOCK_EX) or die "Could not lock the top-up timer.\n";
    my $job = current_job();
    if ($command eq 'until') {
        schedule($value, $job);
    } elsif ($command eq 'deadline') {
        print end_time($job->{ProgramArguments}[-1], time) if $job;
    } elsif ($command eq 'expire') {
        return unless $job && $value eq $job->{Label};
        # RunAtLoad also checks for deadlines missed while logged out.
        return if time < $job->{ProgramArguments}[-1];
        for (1..3) {
            return cancel($job) if charge('disable-top-up');
            sleep 2;
        }
        die "Could not restore the charge limit.\n";
    } elsif ($command eq 'disable-top-up') {
        my $restored = charge($command);
        cancel($job);
        print "Timer cancelled. Check your charge limit.\n" if $job && !$restored;
    } elsif ($command eq 'limit' || $command eq 'full') {
        if (charge($command, defined $value ? ($value) : ()) && $job) {
            cancel($job);
            print "Top-up timer cancelled.\n";
        }
    } else {
        die "Unknown battery command.\n";
    }
}

run(@ARGV) unless caller;
1;
