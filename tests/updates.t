use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP qw(encode_json decode_json);
require "$FindBin::Bin/../workflow/updates.pl";

my $cache = tempdir(CLEANUP => 1);
local $ENV{alfred_workflow_cache} = $cache;
local $ENV{alfred_workflow_version} = '1.5';
my $path = "$cache/latest-version";
my $download = 'https://github.com/roelleor/alfred-battery-charging/releases/latest/download/Battery-Charging.alfredworkflow';
is BatteryUpdates::download_url(), $download, 'fixed GitHub release URL';
open my $readme, '<', "$FindBin::Bin/../README.md" or die $!;
ok scalar(grep { index($_, $download) >= 0 } <$readme>), 'README and Alfred share the same link';
ok BatteryUpdates::newer('1.10', '1.9'), 'numeric minor versions';
ok BatteryUpdates::newer('1.5.1', '1.5'), 'patch upgrade';
ok BatteryUpdates::newer('2.0', '1.99'), 'major upgrade';
for ('1.5', '1.5.0', '1.4.99', '1.5-rc1', '1.2.3.4', 'bogus') {
    ok !BatteryUpdates::newer($_, '1.5'), "ignore $_";
}

my $asset = { name => 'Battery-Charging.alfredworkflow', state => 'uploaded' };
my $info = { tag_name => 'v1.6', assets => [$asset] };
is BatteryUpdates::release_version(encode_json($info)), '1.6', 'stable published release with expected asset';
for my $invalid ({draft=>1}, {prerelease=>1}, {assets=>[]}, {tag_name=>'v1.6-beta'},
        {assets=>[{%$asset, state=>'pending'}]}, {assets=>[{%$asset, name=>'another-file'}]}) {
    ok !defined BatteryUpdates::release_version(encode_json({%$info, %$invalid})), 'skip incompatible release';
}
ok !defined BatteryUpdates::release_version('invalid JSON'), 'ignore bad response';
my $response = '1.6';
{
    no warnings qw(redefine once);
    *BatteryUpdates::fetch_version = sub { return $response; };
}
my $first = {items=>[]};
BatteryUpdates::add_notice($first);
ok $first->{rerun}, 'refresh without blocking the initial results';
wait();
ok -f $path, 'cache the version after a successful check';
my $cached = {items=>[]};
BatteryUpdates::add_notice($cached);
ok !$cached->{rerun}, 'fresh cache avoids network request';
is $cached->{items}[0]{arg}, 'download-update', 'only download on selection';

sub items {
    open my $pipe, '-|', '/usr/bin/perl', "$FindBin::Bin/../workflow/battery-status-result.pl",
        'Mode: 3, limit: 100, available: 80, 100', '', '17:30', @_ or die $!;
    my $json = <$pipe>;
    close $pipe or die $!;
    return decode_json($json)->{items};
}
my $status = items();
like $status->[0]{title}, qr/active until 17:30/, 'status remains first';
like $status->[1]{title}, qr/Update available .* 1\.6/, 'show newer version';
is items('')->[-1]{arg}, 'download-update', 'update appears in top up menu';
is items('disable')->[0]{arg}, 'disable-top-up', 'normal command remains first';
is items('until 1730')->[0]{arg}[0], 'until', 'time selection still works';
$ENV{alfred_workflow_version} = '1.6';
is scalar @{items()}, 1, 'no notice after import';
my $yesterday = time - 90000;
utime $yesterday, $yesterday, $path, "$path.check";
$response = undef;
my $offline = {items=>[]};
BatteryUpdates::add_notice($offline);
ok $offline->{rerun}, 'stale cache refreshes';
wait();
my $retry = {items=>[]};
BatteryUpdates::add_notice($retry);
ok !$retry->{rerun}, 'failed request is throttled';
$ENV{alfred_workflow_version} = '1.5';
is items()->[-1]{arg}, 'download-update', 'last known release remains available offline';
done_testing();
