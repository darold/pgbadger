use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Temp qw(tempdir);
use JSON::XS;

# Query history of the incremental mode (issue #872): each query of the top
# lists shows on how many of the previous days with logs it was seen, or that
# it is new. The queries of each binary file are written into an index file,
# the index files of the finished days are consolidated.

my $pgbadger = File::Spec->rel2abs('pgbadger');
my $dir = tempdir(CLEANUP => 1);
my $PREFIX = '%m [%p]: [%l-1] user=%u,db=%d,app=%a,client=%h ';

sub slurp
{
	open(my $fh, '<', shift) or return '';
	my $s = do { local $/; <$fh> };
	close($fh);
	return $s;
}

# Query old_table every day and new_table only the last day, with temporary
# files, lock waits, cancellations, prepare, bind and execute durations.
sub write_log
{
	my ($file, $days, $db) = @_;

	$db ||= 'shop';
	open(my $o, '>', $file) or die $!;
	my $pid = 100;
	foreach my $i (0 .. $#$days)
	{
		my @q = ('SELECT * FROM old_table ORDER BY x');
		push(@q, 'SELECT * FROM new_table ORDER BY y') if ($i == $#$days);
		my $s = 0;
		foreach my $q (@q)
		{
			$pid++;
			my $p = sprintf("%s 10:00:%02d.000 UTC [%d]: [1-1] user=app,db=%s,app=psql,client=10.0.0.5 ", $days->[$i], $s++, $pid, $db);
			print $o $p, "LOG:  temporary file: path \"base/pgsql_tmp/pgsql_tmp$pid.0\", size 1048576\n";
			print $o $p, "STATEMENT:  $q\n";
			print $o $p, "LOG:  process $pid still waiting for ShareLock on transaction 1 after 1000.100 ms\n";
			print $o $p, "LOG:  process $pid acquired ShareLock on transaction 1 after 2000.200 ms\n";
			print $o $p, "STATEMENT:  $q\n";
			print $o $p, "ERROR:  canceling statement due to statement timeout\n";
			print $o $p, "STATEMENT:  $q\n";
			print $o $p, "LOG:  duration: 10.000 ms  parse <unnamed>: $q\n";
			print $o $p, "LOG:  duration: 5.000 ms  bind <unnamed>: $q\n";
			print $o $p, "LOG:  duration: 2500.000 ms  execute <unnamed>: $q\n";
		}
	}
	close($o);
}

sub run
{
	my ($out, @args) = @_;

	mkdir($out);
	return system($^X, $pgbadger, '-q', '-I', '-O', $out, '--pid-dir', $dir, '--prefix', $PREFIX, @args);
}

# Labels of the query history in each section of an HTML report
sub labels
{
	my $html = shift;

	my %labels = ();
	foreach my $chunk (split(/<div class="analysis-item row" id="/, $html))
	{
		next if ($chunk !~ /^([^"]+)"/);
		my $id = $1;
		my @l = $chunk =~ m{<span class="label label-(?:danger|default)" title="[^"]*">([^<]+)</span>}g;
		$labels{$id} = join(' ', sort @l) if (@l);
	}
	return %labels;
}

my @days = ('2025-03-01', '2025-03-02', '2025-03-03', '2025-03-04');
my $log = "$dir/history.log";
write_log($log, \@days);

my $out = "$dir/out";
is(run($out, $log), 0, 'incremental reports with the query history');

my %labels = labels(slurp("$out/2025/03/04/index.html"));
foreach my $id ('queries-most-frequent-waiting', 'queries-that-waited-most',
		'queries-generating-most-temporary-files', 'queries-generating-largest-temporary-files',
		'queries-generating-most-cancellation', 'queries-generating-most-cancelled',
		'slowest-individual-queries', 'time-consuming-queries', 'most-frequent-queries',
		'normalized-slowest-queries', 'time-consuming-prepare', 'time-consuming-bind')
{
	is($labels{$id}, '3/3 new', "query history in top list $id");
}
like(slurp("$out/2025/03/04/index.html"), qr{title="Seen on 3 of the 3 previous days with logs">3/3</span>}, 'title of the seen label');
is(scalar keys %{{labels(slurp("$out/2025/03/01/index.html"))}}, 0, 'no label without previous day');
is(labels(slurp("$out/2025/03/02/index.html")) ? 1 : 0, 1, 'labels from the second day');

# Index files: consolidated for the finished days, one per binary file for the last day
ok(-f "$out/2025/03/01/queries.idx", 'index of a finished day consolidated');
my @idx = glob("$out/2025/03/01/*.idx");
is(scalar @idx, 1, 'a single index file for a finished day');
@idx = glob("$out/2025/03/04/*.idx");
my @bin = glob("$out/2025/03/04/*.bin");
is(scalar @idx, scalar @bin, 'an index file per binary file for the last day');

# Weekly report: compared with the days before the week (2025-03-02 is a Sunday)
%labels = labels(slurp("$out/2025/week-10/index.html"));
is($labels{'time-consuming-queries'}, '1/1 new', 'weekly report compared with the days before the week');
%labels = labels(slurp("$out/2025/week-09/index.html"));
is(scalar keys %labels, 0, 'no label in the first week');

# Index of the days written without query history, built when needed
unlink(glob("$out/2025/03/0[123]/*.idx"));
unlink("$out/2025/03/04/index.html");
is(system($^X, $pgbadger, '-q', '-O', $out, '--pid-dir', $dir, '--day-report', '2025-03-04'), 0, 'daily report without the index of the previous days');
ok(-f "$out/2025/03/01/queries.idx" && -f "$out/2025/03/03/queries.idx", 'missing index files built');
%labels = labels(slurp("$out/2025/03/04/index.html"));
is($labels{'time-consuming-queries'}, '3/3 new', 'query history with the index files built');

# Text and JSON outputs
my $txt = "$dir/txt";
is(run($txt, '-o', 'out.txt', $log), 0, 'incremental text reports');
my $report = slurp("$txt/2025/03/04/out.txt");
like($report, qr{SELECT \* FROM old_table ORDER BY x; \[seen 3/3\]}, 'seen query in text report');
like($report, qr{SELECT \* FROM new_table ORDER BY y; \[new\]}, 'new query in text report');
my $js = "$dir/js";
is(run($js, '-o', 'out.json', $log), 0, 'incremental JSON reports');
my $json = decode_json(slurp("$js/2025/03/04/out.json"));
is($json->{query_history}{days}, 3, 'number of days of the query history in JSON report');
is(join(' ', sort values %{$json->{query_history}{seen}}), '0 3', 'query history of each normalized query in JSON report');

# Disabled
my $off = "$dir/off";
is(run($off, '--query-history', '0', $log), 0, 'incremental reports without query history');
is(scalar glob("$off/2025/03/01/*.idx"), undef, 'no index file without query history');
unlike(slurp("$off/2025/03/04/index.html"), qr{previous days with logs}, 'no label without query history');

# Shorter history
my $short = "$dir/short";
is(run($short, '--query-history', '2', $log), 0, 'incremental reports with 2 days of query history');
%labels = labels(slurp("$short/2025/03/04/index.html"));
is($labels{'time-consuming-queries'}, '2/2 new', 'query history over 2 days');

# Per database: the history of a database does not use the other databases
my $logE = "$dir/explode.log";
write_log($logE, \@days, 'shop');
open(my $o, '>>', $logE) or die $!;
print $o "2025-03-05 10:00:00.000 UTC [900]: [1-1] user=app,db=crm,app=psql,client=10.0.0.5 LOG:  duration: 2500.000 ms  statement: SELECT * FROM old_table ORDER BY x\n";
close($o);
my $outE = "$dir/outE";
is(run($outE, '-E', $logE), 0, 'incremental reports per database');
%labels = labels(slurp("$outE/crm/2025/03/05/index.html"));
is($labels{'time-consuming-queries'}, 'new', 'query history per database');

# The same with JSON and HTML reports built together
my $outEJ = "$dir/outEJ";
is(run($outEJ, '-E', '-o', 'out.html', '-o', 'out.json', $logE), 0, 'incremental HTML and JSON reports per database');
%labels = labels(slurp("$outEJ/crm/2025/week-10/out.html"));
is($labels{'time-consuming-queries'}, 'new', 'query history of the first database next to JSON');
%labels = labels(slurp("$outEJ/shop/2025/week-10/out.html"));
is($labels{'time-consuming-queries'}, '1/1 new', 'query history of the second database next to JSON');
$json = decode_json(slurp("$outEJ/shop/2025/week-10/out.json"));
is(join(' ', sort values %{$json->{query_history}{seen}}), '0 1', 'query history per database in JSON report');

# Not outside of the incremental mode
my $single = "$dir/single.html";
is(system($^X, $pgbadger, '-q', '--pid-dir', $dir, '--prefix', $PREFIX, '-o', $single, $log), 0, 'report outside of incremental mode');
unlike(slurp($single), qr{previous days with logs}, 'no query history outside of incremental mode');

done_testing();
