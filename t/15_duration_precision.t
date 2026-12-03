use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;

# Sub-millisecond min/max/avg durations must not be rounded to 0ms,
# they are reported with 3 digits after the decimal point.

my $dir = tempdir(CLEANUP => 1);
my $log = File::Spec->catfile($dir, 'synthetic.log');
my $txt = File::Spec->catfile($dir, 'report.txt');
open(my $input, '>', $log) or die $!;
my $sec = 0;
foreach my $d ('0.040', '0.052', '0.064', '999.9999')
{
	printf $input "2026-10-12 12:00:%02d UTC [105]: user=demo_user,db=demo_db,app=demo_app,client=example.test LOG:  duration: %s ms  statement: SELECT 55 AS demo_value;\n", $sec++, $d;
}
close($input);
is(system($^X, 'pgbadger', '-q', '--no-fork', '-f', 'stderr',
	'-p', '%t [%p]: user=%u,db=%d,app=%a,client=%h ',
	'--tempdir', $dir, '--pid-file', File::Spec->catfile($dir, 'pgbadger.pid'),
	'-x', 'text', '-o', $txt, $log), 0, 'generate text report from synthetic log');
open(my $output, '<', $txt) or die $!;
my $report = do { local $/; <$output> };
close($output);

# min / max (rounding must not overflow to 1000ms) / avg
like($report, qr{ - 4 - 0\.04ms/1s/250\.039ms - }, 'min/max/avg keep 3 decimals');
like($report, qr{^\d+\) 0\.052ms }m, 'sub-millisecond query duration is not rounded to 0ms');
unlike($report, qr{1000(?:\.\d+)?ms}, 'rounding does not produce 1000ms');

done_testing();
