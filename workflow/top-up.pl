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
my $bundle = 'com.roelbousardt.alfred.batterycharging';
my $label = "$bundle.timer";
my $data = "$ENV{HOME}/Library/Application Support/Alfred/Workflow Data/$bundle";
my $pending = "$data/pending";
my $deadline = "$pending/deadline";
my $agents = "$ENV{HOME}/Library/LaunchAgents";
my $plist = "$agents/$label.plist";
my $legacy = "$agents/$bundle.until.plist";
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

sub launchctl {
    return system('/bin/launchctl', @_) == 0;
}

sub registered {
    return capture('/bin/launchctl', 'list') =~ /\s\Q$label\E$/m;
}

sub ensure_agent {
    make_path($pending, {mode => 0700}) unless -d $pending;
    my $loaded = registered();
    if (-f $plist) {
        my $agent = decode_json(capture('/usr/bin/plutil', '-convert', 'json', '-o', '-', $plist));
        if ($agent->{ProgramArguments}[0] eq $helper) {
            return if $loaded;
            return if launchctl('bootstrap', $domain, $plist);
            die "Could not load the top-up timer. Check Login Items & Extensions.\n";
        }
    }
    # Reinstall only if Alfred moved the workflow to a different directory.
    if ($loaded) {
        launchctl('bootout', "$domain/$label") or die "Could not update the timer agent.\n";
    }
    make_path($agents) unless -d $agents;
    my $agent = {
        Label => $label,
        ProgramArguments => [$helper, 'timer', $pending, $script],
        QueueDirectories => [$pending],
    };
    open my $pipe, '|-', '/usr/bin/plutil', '-convert', 'xml1', '-o', "$plist.tmp", '-'
        or die "Could not prepare the timer agent.\n";
    print $pipe encode_json($agent);
    close $pipe && rename("$plist.tmp", $plist)
        or die "Could not save the timer agent.\n";
    launchctl('bootstrap', $domain, $plist) || registered()
        or die "Could not register the top-up timer. Check Login Items & Extensions.\n";
}

# Version 1.3 stored the deadline in a one-off agent. Keep that callback
# working across an upgrade until it expires or the timer is replaced.
sub legacy_timer {
    return unless -f $legacy;
    my $job = decode_json(capture('/usr/bin/plutil', '-convert', 'json', '-o', '-', $legacy));
    return unless $job->{Label} =~ /^\Q$bundle\E\.until\.[A-Fa-f0-9-]+$/
        && $job->{ProgramArguments}[-1] =~ /^[0-9]{10}$/;
    return $job;
}

sub retire_legacy {
    my ($old) = @_;
    return unless $old;
    unlink $legacy or die "Could not remove the previous timer.\n";
    launchctl('bootout', "$domain/$old->{Label}");
}

sub read_deadline {
    return unless -f $deadline;
    open my $file, '<', $deadline or die "Could not read the top-up deadline.\n";
    my $end = <$file>;
    die "Invalid top-up deadline.\n" unless defined $end && $end =~ /\A[0-9]{10}\z/;
    return $end;
}

sub save_deadline {
    my ($end) = @_;
    if (!defined $end) {
        return unless -e $deadline;
        unlink $deadline or die "Could not cancel the top-up timer.\n";
        return;
    }
    # Only the finished file belongs in the directory watched by launchd.
    open my $file, '>', "$data/deadline.tmp" or die "Could not prepare the timer.\n";
    print $file $end;
    close $file && rename("$data/deadline.tmp", $deadline)
        or die "Could not save the top-up deadline.\n";
}

sub arm_timer {
    my ($end, $previous) = @_;
    my $changed = !defined $previous || $previous ne $end;
    save_deadline($end) if $changed;
    # launchd may still be attaching its directory monitor immediately after
    # bootstrap. Without -k, kickstart leaves an already waiting helper alone.
    if (!launchctl('kickstart', "$domain/$label")) {
        save_deadline($previous) if $changed;
        die "Could not start the timer agent. Check Login Items & Extensions.\n";
    }
}

sub charge {
    return system($helper, @_) == 0;
}

sub run {
    my ($command, $value) = @_;
    if ($command eq 'download-update') {
        require(dirname($script) . '/updates.pl');
        exec '/usr/bin/open', BatteryUpdates::download_url() or die "Could not open the download.\n";
    }
    if ($command eq 'preview') {
        my $status = eval { capture($helper, 'status') };
        print encode_json({ items => [preview($value // '', time, $status)] }), "\n";
        return;
    }
    # Keep callbacks and Alfred actions serialized while changing the deadline.
    open my $lock, '<', $script or die "Could not open the top-up script.\n";
    flock($lock, LOCK_EX) or die "Could not lock the top-up timer.\n";
    my $old = legacy_timer();
    my $saved = read_deadline();
    my $end = $saved // ($old ? $old->{ProgramArguments}[-1] : undef);

    if ($command eq 'deadline') {
        print end_time($end, time) if defined $end;
        return;
    }
    if ($command eq 'install') {
        ensure_agent();
        arm_timer($end, $saved) if defined $end;
        retire_legacy($old);
        return;
    }
    if ($command eq 'uninstall') {
        die "Cancel the active timer before removing the agent.\n" if defined $end;
        if (registered()) {
            launchctl('bootout', "$domain/$label") or die "Could not unload the timer agent.\n";
        }
        return unless -e $plist;
        unlink $plist or die "Could not remove the timer agent.\n";
        return;
    }
    if ($command eq 'until') {
        die "Choose a future time and try again.\n"
            unless $value =~ /\A[0-9]{10}\z/ && $value > time && $value <= time + 25 * 3600;
        ensure_agent();
        arm_timer($value, $saved);
        if ($value <= time || !charge('timed-full')) {
            save_deadline($saved);
            die "Could not start the timed top-up.\n";
        }
        retire_legacy($old);
        print 'Top-up active until ' . end_time($value, time) . ".\n";
        return;
    }

    if ($command eq 'expire') {
        # A queued callback must never end a later top-up.
        return unless defined $end && time >= $end;
        return unless $value eq (defined $saved ? $saved : $old->{Label});
        for (1..3) {
            last if charge('disable-top-up');
            die "Could not restore the charge limit.\n" if $_ == 3;
            sleep 2;
        }
    } elsif ($command eq 'disable-top-up') {
        my $restored = charge($command);
        print "Timer cancelled. Check your charge limit.\n" if defined $end && !$restored;
    } elsif ($command eq 'limit' || $command eq 'full') {
        return unless charge($command, defined $value ? ($value) : ());
        print "Top-up timer cancelled.\n" if defined $end;
    } else {
        die "Unknown battery command.\n";
    }
    save_deadline(undef) if defined $saved;
    retire_legacy($old);
}

run(@ARGV) unless caller;
1;
