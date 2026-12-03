use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;

# Histogram of query times adapts to the logged durations: with the default
# inbounds leading and trailing empty ranges are not reported, ex: with
# log_min_duration_statement = 1000. Durations lower than the first custom
# inbound are reported in a "< first" range instead of being lost.
# See https://github.com/darold/pgbadger/issues/764

my $dir = tempdir(CLEANUP => 1);
my $log = File::Spec->catfile($dir, 'histogram.log');
my $PREFIX = '%m [%p]: [%l-1] db=%d,user=%u ';
open(my $input, '>', $log) or die $!;
my $i = 0;
foreach my $d ('500.0', '1200.5', '1800.0', '3000.0', '4200.0', '7000.0', '9000.0', '15000.0', '45000.0', '70000.0')
{
	$i++;
	printf $input "2026-12-03 10:00:%02d.000 UTC [10%02d]: [1-1] db=app,user=u LOG:  duration: %s ms  statement: SELECT pg_sleep(%d);\n", $i, $i, $d, $i;
}
close($input);

sub histogram_rows
{
	my ($name, @opts) = @_;
	my $out = File::Spec->catfile($dir, "$name.html");
	my $ret = system($^X, 'pgbadger', '-q', '--no-fork', '--tempdir', $dir,
		'--pid-file', File::Spec->catfile($dir, "$name.pid"), '-p', $PREFIX, '-o', $out, @opts);
	open(my $fh, '<', $out) or return ($ret, '');
	my $html = do { local $/; <$fh> };
	close($fh);
	my ($section) = $html =~ m{id="histogram-query-times"(.*?)end of queries by type}s;
	my @rows = ();
	while ($section =~ m{<tr><td>([^<]*)</td><td>([\d,]+)</td><td>([\d.]+)%</td></tr>}g) {
		push(@rows, "$1=$2");
	}
	return ($ret, join(' ', @rows));
}

my ($ret, $rows) = histogram_rows('default', $log);
is($ret, 0, 'default inbounds: generate report');
is($rows, '500ms-1s=1 1s-2s500ms=2 2s500ms-5s=2 5s-10s=2 10s-30s=1 30s-1m=1 1m-5m=1',
	'default inbounds: empty leading and trailing ranges are not reported');

($ret, $rows) = histogram_rows('custom', '--histogram-query', '1000,2000,5000,10000,30000,60000', $log);
is($ret, 0, 'custom inbounds: generate report');
is($rows, '&lt; 1s=1 1s-2s=2 2s-5s=2 5s-10s=2 10s-30s=1 30s-1m=1 &gt; 1m=1',
	'custom inbounds: all ranges are reported, duration lower than the first inbound is not lost');

# Binary file built with other inbounds is moved to the current ones
my $bin = File::Spec->catfile($dir, 'custom.bin');
is(system($^X, 'pgbadger', '-q', '--no-fork', '--tempdir', $dir, '--pid-file', File::Spec->catfile($dir, 'bin.pid'),
	'-p', $PREFIX, '--histogram-query', '0,1000,10000', '-o', $bin, $log), 0, 'build binary file with custom inbounds');
($ret, $rows) = histogram_rows('frombin', $bin);
is($ret, 0, 'report from binary file');
is($rows, '0ms-1ms=1 1ms-2ms=0 2ms-5ms=0 5ms-10ms=0 10ms-25ms=0 25ms-50ms=0 50ms-100ms=0 100ms-250ms=0 250ms-500ms=0 500ms-1s=0 1s-2s500ms=6 2s500ms-5s=0 5s-10s=0 10s-30s=3',
	'counts of binary file are moved to the range including their lower bound');

done_testing();
