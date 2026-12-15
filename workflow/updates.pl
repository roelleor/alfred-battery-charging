package BatteryUpdates;

use strict;
use warnings;
use utf8;
use Fcntl qw(:flock);
use File::Path qw(make_path);
use JSON::PP qw(decode_json);
use POSIX ();

my $repo = 'roelleor/alfred-battery-charging';
my $asset = 'Battery-Charging.alfredworkflow';
my $version = qr/[0-9]+\.[0-9]+(?:\.[0-9]+)?/;

sub download_url {
    return "https://github.com/$repo/releases/latest/download/$asset";
}

sub newer {
    my ($latest, $installed) = @_;
    return 0 unless $latest =~ /\A$version\z/ && $installed =~ /\A$version\z/;
    my @a = split /\./, $latest;
    my @b = split /\./, $installed;
    for (0..2) {
        my $difference = ($a[$_] // 0) <=> ($b[$_] // 0);
        return $difference > 0 if $difference;
    }
    return 0;
}

sub release_version {
    my ($json) = @_;
    my $info = eval { decode_json($json) };
    return unless ref($info) eq 'HASH' && !$info->{draft} && !$info->{prerelease};
    return unless ref($info->{assets}) eq 'ARRAY' && grep {
        ref($_) eq 'HASH' && ($_->{name} // '') eq $asset && ($_->{state} // '') eq 'uploaded'
    } @{$info->{assets}};
    return ($info->{tag_name} // '') =~ /\Av($version)\z/ ? $1 : undef;
}

sub fetch_version {
    open my $pipe, '-|', '/usr/bin/curl', '-q', '--fail', '--silent', '--max-time', '4',
        '--max-filesize', '1048576', "https://api.github.com/repos/$repo/releases/latest" or return;
    local $/;
    my $json = <$pipe>;
    close $pipe or return;
    return release_version($json);
}

sub refresh {
    my ($path) = @_;
    return if -f $path && time - (stat $path)[9] < 86400;
    open my $lock, '>>', "$path.check" or return;
    return unless flock($lock, LOCK_EX | LOCK_NB);
    # A failed check leaves the last known release intact. Retry after an hour.
    return if -s $lock && time - (stat $lock)[9] < 3600;
    truncate($lock, 0) && syswrite($lock, '1') or return;
    my $pid = fork();
    return unless defined $pid;
    return 1 if $pid;

    # Close Alfred's pipes so the results can appear while GitHub responds.
    open STDOUT, '>', '/dev/null' or POSIX::_exit(1);
    open STDERR, '>', '/dev/null' or POSIX::_exit(1);
    open STDIN, '<', '/dev/null' or POSIX::_exit(1);
    my $latest = fetch_version();
    if (defined $latest && open(my $file, '>', "$path.tmp")) {
        print $file $latest;
        close $file && rename("$path.tmp", $path);
    }
    POSIX::_exit(0);
}

sub add_notice {
    my ($results) = @_;
    my $cache = $ENV{alfred_workflow_cache};
    my $installed = $ENV{alfred_workflow_version};
    return unless $cache && $installed && $installed =~ /\A$version\z/;
    make_path($cache) unless -d $cache;
    my $path = "$cache/latest-version";
    $results->{rerun} = 2 if refresh($path);
    open my $file, '<', $path or return;
    my $latest = <$file> // '';
    return unless newer($latest, $installed);
    push @{$results->{items}}, {
        title => "Update available · Battery Charging $latest",
        subtitle => "Installed $installed · Press Return to download, then open the file in Alfred",
        arg => 'download-update',
        icon => { path => 'icon.png' },
    };
}

1;
