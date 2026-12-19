use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;

# Statistics about queries cancelled by a statement timeout must be kept when
# the log is parsed by a child process and when they are loaded from a binary
# file: cancelled_info and top_cancelled_info were not saved in the binary
# data, the number of cancelled queries was always 0 and the lists of
# cancelled queries were empty.

my $dir = tempdir(CLEANUP => 1);
my $PREFIX = '%t [%p]: [%l-1] user=%u,db=%d,app=%a,client=%h ';

my $log = File::Spec->catfile($dir, 'cancel.log');
open(my $o, '>', $log) or die $!;
print $o <<'EOF';
2025-01-01 10:00:00 UTC [100]: [1-1] user=u1,db=d1,app=psql,client=10.0.0.1 ERROR:  canceling statement due to statement timeout
2025-01-01 10:00:00 UTC [100]: [2-1] user=u1,db=d1,app=psql,client=10.0.0.1 STATEMENT:  SELECT pg_sleep(10)
2025-01-01 10:00:05 UTC [101]: [1-1] user=u1,db=d1,app=psql,client=10.0.0.1 ERROR:  canceling statement due to statement timeout
2025-01-01 10:00:05 UTC [101]: [2-1] user=u1,db=d1,app=psql,client=10.0.0.1 STATEMENT:  SELECT pg_sleep(20)
2025-01-01 10:00:06 UTC [102]: [1-1] user=u1,db=d1,app=psql,client=10.0.0.1 LOG:  duration: 1.000 ms  statement: SELECT 1
EOF
close($o);

sub run
{
	my ($name, $input, @opts) = @_;
	my $out = File::Spec->catfile($dir, $name);
	my $ret = system($^X, 'pgbadger', '-q', '--tempdir', $dir, '--prefix', $PREFIX,
		'--pid-file', File::Spec->catfile($dir, "$name.pid"), '-o', $out, @opts, $input);
	return ($ret, $out) if ($out =~ /\.bin$/);
	open(my $fh, '<', $out) or return ($ret, '');
	my $txt = do { local $/; <$fh> };
	close($fh);
	return ($ret, $txt);
}

sub check_report
{
	my ($label, $txt) = @_;
	like($txt, qr/Number cancelled queries: 2\n/, "$label: number of cancelled queries");
	like($txt, qr/- Queries most cancelled \(N\) -+\n\nRank\s+Count\s+Query\n1\)\s+2 - select pg_sleep\(\?\);/,
		"$label: queries most cancelled");
	# Both entries have the same count, their order is not significant
	my ($list) = ($txt =~ /- Queries generating the most cancellation -+\n\nRank\s+Times cancelled\s+Query\n((?:\d+\)[^\n]+\n)+)/);
	$list ||= '';
	like($list, qr/^\d\)\s+1 - 2025-01-01 10:00:00 .* - SELECT pg_sleep\(10\);$/m, "$label: first query generating cancellation");
	like($list, qr/^\d\)\s+1 - 2025-01-01 10:00:05 .* - SELECT pg_sleep\(20\);$/m, "$label: second query generating cancellation");
}

# Log parsed by a child process
my ($ret, $txt) = run('out_fork.txt', $log);
is($ret, 0, 'report with a child process');
check_report('child process', $txt);

# Log parsed by the main process
($ret, $txt) = run('out_nofork.txt', $log, '--no-fork');
is($ret, 0, 'report without fork');
check_report('no fork', $txt);

# Report built from a binary file
my $bin;
($ret, $bin) = run('out.bin', $log);
is($ret, 0, 'binary output');
($ret, $txt) = run('out_bin.txt', $bin, '--format', 'binary');
is($ret, 0, 'report from binary file');
check_report('binary file', $txt);

done_testing();
