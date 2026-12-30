use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use Storable qw(fd_retrieve store_fd);

# The numbers of prepare, bind and execute were stored as global counters
# while the reports and load_stats() use them per database: the "Ratio of
# bind vs prepare" and "Ratio between prepared and usual statements" were
# always 0. load_stats() was also taking these global counters for databases.

my $dir = tempdir(CLEANUP => 1);
my $PREFIX = '%m [%p]: [%l-1] user=%u,db=%d,app=%a,client=%h ';

my $log = File::Spec->catfile($dir, 'prepared.log');
open(my $o, '>', $log) or die $!;
my $p = 'user=app,db=shop,app=jdbc,client=10.0.0.1';
print $o "2025-01-01 10:00:00.100 UTC [100]: [1-1] $p LOG:  duration: 0.050 ms  parse S_1: SELECT * FROM items WHERE id = \$1\n";
my $l = 2;
foreach my $i (1 .. 3)
{
	print $o "2025-01-01 10:00:0$i.200 UTC [100]: [$l-1] $p LOG:  duration: 0.060 ms  bind S_1: SELECT * FROM items WHERE id = \$1\n"; $l++;
	print $o "2025-01-01 10:00:0$i.200 UTC [100]: [$l-1] $p DETAIL:  parameters: \$1 = '$i'\n"; $l++;
	print $o "2025-01-01 10:00:0$i.300 UTC [100]: [$l-1] $p LOG:  duration: 1.500 ms  execute S_1: SELECT * FROM items WHERE id = \$1\n"; $l++;
	print $o "2025-01-01 10:00:0$i.300 UTC [100]: [$l-1] $p DETAIL:  parameters: \$1 = '$i'\n"; $l++;
}
print $o "2025-01-01 10:00:05.000 UTC [101]: [1-1] user=app,db=shop,app=psql,client=10.0.0.2 LOG:  duration: 0.500 ms  statement: UPDATE items SET n = n + 1 WHERE id = 4\n";
close($o);

sub run
{
	my ($out, @args) = @_;
	my $f = File::Spec->catfile($dir, $out);
	my $ret = system($^X, 'pgbadger', '-q', '--tempdir', $dir,
		'--pid-file', File::Spec->catfile($dir, "$out.pid"), '-o', $f, @args);
	return ($ret, $f);
}

sub ratios
{
	my $f = shift;
	open(my $fh, '<', $f) or return ('', '');
	my $html = do { local $/; <$fh> };
	close($fh);
	my ($bind) = $html =~ m{<span class="figure">([^<]+)</span> <span class="figure-label">Ratio of bind vs prepare};
	my ($usual) = $html =~ m{<span class="figure">([^<]+)</span> <span class="figure-label">Ratio between prepared and "usual" statements};
	return ($bind // '', $usual // '');
}

# 3 execute for 1 prepare, 3 executed queries for 4 queries
foreach my $j (1, 2)
{
	my ($ret, $f) = run("out_j$j.html", '-j', $j, '--prefix', $PREFIX, $log);
	is($ret, 0, "html report with -j $j");
	my ($bind, $usual) = ratios($f);
	is($bind, '3.00', "-j $j: ratio of bind vs prepare");
	is($usual, '75.00 %', "-j $j: ratio between prepared and usual statements");
}

# Same values from a binary file
my ($ret, $bin) = run('out.bin', '--prefix', $PREFIX, $log);
is($ret, 0, 'binary output');
open(my $in, '<', $bin) or die $!;
my $stats = fd_retrieve($in);
close($in);
is($stats->{overall_stat}{postgres}{prepare}, 1, 'number of prepare per database');
is($stats->{overall_stat}{postgres}{bind}, 3, 'number of bind per database');
is($stats->{overall_stat}{postgres}{execute}, 3, 'number of execute per database');
ok(!exists $stats->{overall_stat}{execute}, 'no global execute entry');

my $f;
($ret, $f) = run('out_bin.html', '--format', 'binary', $bin);
is($ret, 0, 'html report from binary file');
my ($bind, $usual) = ratios($f);
is($bind, '3.00', 'binary: ratio of bind vs prepare');
is($usual, '75.00 %', 'binary: ratio between prepared and usual statements');

# Binary files from previous versions: global counters or empty entries
# named prepare, bind and execute must not be loaded as databases
$stats->{overall_stat}{prepare} = 1;
$stats->{overall_stat}{bind} = { 'queries_number' => 0, 'bind' => 0 };
$stats->{overall_stat}{execute} = { 'queries_number' => 0, 'execute' => 0 };
my $old = File::Spec->catfile($dir, 'old.bin');
open(my $ob, '>', $old) or die $!;
store_fd($stats, $ob);
close($ob);
my $reload;
($ret, $reload) = run('reload.bin', '--format', 'binary', $old);
is($ret, 0, 'reload of an old binary file');
open($in, '<', $reload) or die $!;
my $new = fd_retrieve($in);
close($in);
ok(!exists $new->{overall_stat}{$_}, "old binary: no $_ entry") for ('prepare', 'bind', 'execute');
is($new->{overall_stat}{postgres}{execute}, 3, 'old binary: execute per database kept');

# The types of p1(int[]) were used in a regexp with the name and pgBadger
# stopped reading the log at the DETAIL line.
open($o, '>', $log) or die $!;
print $o "2025-01-01 10:00:01.000 UTC [100]: [1-1] $p LOG:  duration: 2.500 ms  statement: EXECUTE p1('{7}');\n";
print $o "2025-01-01 10:00:01.000 UTC [100]: [2-1] $p DETAIL:  prepare: PREPARE p1(int[]) AS SELECT \$1;\n";
print $o "2025-01-01 10:00:02.000 UTC [100]: [3-1] $p LOG:  duration: 1.500 ms  statement: SELECT 42;\n";
close($o);

($ret, $f) = run('array.txt', '--prefix', $PREFIX, $log);
is($ret, 0, 'text report with an array parameter');
open($in, '<', $f) or die $!;
my $txt = do { local $/; <$in> };
close($in);
like($txt, qr/^Number of queries: 2$/m, 'log read after the PREPARE detail');
like($txt, qr/ - EXECUTE p1\('\{7\}'\);/, 'EXECUTE kept as logged');
like($txt, qr/ - SELECT 42;/, 'next query found');

done_testing();
