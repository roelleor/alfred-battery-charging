use strict;
use warnings;
use utf8;
use FindBin;
use JSON::PP qw(encode_json);

# Both charge status and the top-up menu use the same read-only snapshot.
my ($setting, $battery, $deadline, $query) = @ARGV;
my ($mode, $limit) = $setting =~ /\AMode: (\d+), limit: (\d+),/;
my ($percent, $details) = $battery =~ /^\s*-InternalBattery-\S+.*?\s(\d+)%;\s*([^\n]*)/m;
my ($source) = $battery =~ /^Now drawing from '([^']+)'/m;
$details //= '';

my $limit_title = 'Charge limit unavailable';
my $top_up;
my $icon = 'icon.png';
if (defined $mode) {
    if ($mode == 3) {
        # macOS reports the temporary 100% limit while Charge to Full Now is active.
        $limit_title = 'Temporary 100% limit';
        $top_up = $deadline ? "Top-up active until $deadline" : 'Top-up active · No timer';
        $icon = 'battery-100.png';
    } elsif ($mode == 0) {
        $limit_title = 'Charge limit off';
        $top_up = 'Top-up inactive';
    } else {
        $limit_title = "Charge limit $limit%";
        $top_up = 'Top-up inactive';
        $icon = "battery-$limit.png" if $limit =~ /\A(?:80|85|90|95|100)\z/;
    }
}

my %sources = ('AC Power' => 'Plugged in', 'Battery Power' => 'On battery power');
my ($state) = $details =~ /\b(not charging|finishing charge|discharging|charging|charged)\b/i;
my ($estimate) = $details =~ /\b(\d+:\d{2} remaining)\b/;
my $estimate_label;
if (defined $estimate && $estimate ne '0:00 remaining') {
    $estimate_label = $estimate;
    $estimate_label =~ s/remaining$/to full/ if defined $state && lc($state) eq 'charging' && ($mode // -1) == 3;
}
my $battery_status = defined $percent ? "Battery $percent%" : 'Battery reading unavailable';
my @subtitle = grep { defined && length } (
    $battery_status,
    $sources{$source // ''},
    defined $state ? ucfirst(lc $state) : undef,
    $estimate_label,
);

my $status = {
    title    => join(' · ', grep { defined } ($top_up, $limit_title)),
    subtitle => join(' · ', @subtitle),
    valid    => JSON::PP::false,
    icon     => { path => $icon },
};

sub top_up_commands {
    my ($input) = @_;
    $input = lc $input;
    $input =~ s/^\s+|\s+$//g;
    my $timed = defined $mode && $mode == 3 && $deadline;
    my @commands;
    if (index('enable', $input) == 0) {
        push @commands, {
            title => 'Top Up Enable',
            subtitle => $timed ? 'Cancel the timer and continue topping up' : 'Charge toward 100% without a timer',
            arg => 'full', autocomplete => 'enable',
            icon => { path => 'battery-100.png' },
        };
    }
    if (index('until', $input) == 0 || $input =~ /^until\s/) {
        require "$FindBin::Bin/top-up.pl";
        my ($clock) = $input =~ /^until\s+(.+)$/;
        my $item = preview($clock // '', time, $setting);
        if ($item->{valid}) {
            $item->{arg} = ['until', $item->{arg}];
        } elsif (!defined $clock) {
            $item->{autocomplete} = 'until ';
        }
        push @commands, $item;
    }
    if (index('disable', $input) == 0) {
        push @commands, {
            title => 'Top Up Disable',
            subtitle => $timed ? 'Cancel the timer and restore your charge limit' : 'Restore your normal charge limit',
            arg => 'disable-top-up', autocomplete => 'disable',
            icon => { path => '4BA428C0-1D95-4588-ACD8-CA83F6B8FFF7.png' },
        };
    }
    return @commands;
}

my @items = ($status);
if (defined $query) {
    my @commands = top_up_commands($query);
    # Keep Return on the requested command once the user begins typing.
    @items = $query =~ /\S/ ? (@commands, $status) : ($status, @commands);
}
my $results = { items => \@items };
# A missing cache or offline update service must never hide battery controls.
eval {
    require "$FindBin::Bin/updates.pl";
    BatteryUpdates::add_notice($results);
};
print encode_json($results), "\n";
