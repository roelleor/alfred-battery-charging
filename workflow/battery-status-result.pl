use strict;
use warnings;
use utf8;
use JSON::PP qw(encode_json);

# Format read-only readings from PowerUI and pmset as one Alfred result.
my ($setting, $battery) = @ARGV;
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
        $top_up = 'Top-up active';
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
my $battery_status = defined $percent ? "Battery $percent%" : 'Battery reading unavailable';
my @subtitle = grep { defined && length } (
    $battery_status,
    $sources{$source // ''},
    defined $state ? ucfirst(lc $state) : undef,
    defined $estimate && $estimate ne '0:00 remaining' ? $estimate : undef,
);

print encode_json({
    items => [{
        title    => join(' · ', grep { defined } ($top_up, $limit_title)),
        subtitle => join(' · ', @subtitle),
        valid    => JSON::PP::false,
        icon     => { path => $icon },
    }],
}), "\n";
