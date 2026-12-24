use Test::More tests => 16;
use JSON::XS;
use File::Temp qw(tempdir);

# Statistics loaded from several binary files must be merged without losing
# or adding anything, and must not be kept from one report to the next one.

# The order of equal entries in the reports must not change
$ENV{PERL_HASH_SEED} = 0;
$ENV{PERL_PERTURB_KEYS} = 0;

my $tmp = tempdir('pgbadger_merge_XXXX', TMPDIR => 1, CLEANUP => 1);
my $cmd = "perl pgbadger -q --pid-dir $tmp -f stderr -p '%t [%p]: user=%u,db=%d,app=%a,client=%h '";

sub slurp
{
	my $file = shift;
	open(my $in, '<', $file) or return '';
	local $/ = undef;
	my $content = <$in>;
	close($in);
	return $content;
}

sub write_log
{
	my ($file, @lines) = @_;
	open(my $out, '>', "$tmp/$file") or die "can't write $tmp/$file: $!";
	print $out "$_\n" foreach (@lines);
	close($out);
}

sub line { return "2026-12-$_[0] UTC [$_[1]]: user=joe,db=app,app=psql,client=10.0.0.1 LOG:  $_[2]"; }

####
# Incremental mode: 3 queries the first day, 2 the second day, same week
####
write_log('inc.log',
	(map { line("08 10:00:0$_", 100, "duration: $_.000 ms  statement: SELECT * FROM t1 WHERE id = $_") } (1 .. 3)),
	(map { line("09 10:00:0$_", 100, "duration: $_.000 ms  statement: SELECT * FROM t1 WHERE id = $_") } (1 .. 2)));

my %reports = ();
foreach my $jobs (1, 2)
{
	my $dir = "$tmp/inc$jobs";
	mkdir($dir);
	`$cmd -I -O $dir --noreport $tmp/inc.log`;
	`$cmd -I -O $dir -j $jobs --rebuild`;
	foreach my $r ('2026/12/08', '2026/12/09', '2026/week-50')
	{
		my $html = slurp("$dir/$r/index.html");
		# Remove what depends of the execution
		$html =~ s/content="\w+ \w+ +\d+ [\d:]+ \d+"//g;
		$html =~ s/<li>Generated on .*//;
		$html =~ s/( log entries in ).*/$1/;
		$reports{$jobs}{$r} = $html;
	}
}
my %expected = ('2026/12/08' => 3, '2026/12/09' => 2, '2026/week-50' => 5);
foreach my $r (sort keys %expected)
{
	like($reports{1}{$r}, qr{<tr><td>joe</td><td>Total</td><td>$expected{$r}</td>}, "Queries of the user in $r");
	like($reports{1}{$r}, qr{<tr><td>10\.0\.0\.1</td><td>Total</td><td>$expected{$r}</td>}, "Queries of the host in $r");
	ok($reports{1}{$r} eq $reports{2}{$r}, "Same report with -j 2 for $r");
}

####
# Two files covering the same minute
####
my $chk = 'checkpoint complete: wrote 8279 buffers (50.5%); 0 WAL file(s) added, 0 removed, 0 recycled; write=2.277 s, sync=0.194 s, total=2.532 s; sync files=13, longest=0.175 s, average=0.014 s; distance=';
my $q = "2026-12-08 10:00:30 UTC [%d]: user=joe,db=app,app=psql,client=10.0.0.1 STATEMENT:  UPDATE t1 SET a = 1 WHERE id = 1";
write_log('a.log',
	line('08 10:00:01', 1, $chk . '100 kB, estimate=200 kB'),
	line('08 10:00:02', 1, 'checkpoints are occurring too frequently (12 seconds apart)'),
	line('08 10:00:30', 10, 'process 10 acquired ShareLock on transaction 1 after 1000.000 ms'), sprintf($q, 10));
write_log('b.log',
	line('08 10:00:10', 1, $chk . '300 kB, estimate=400 kB'),
	line('08 10:00:30', 11, 'process 11 acquired ShareLock on transaction 1 after 5000.000 ms'), sprintf($q, 11));
write_log('c.log', line('08 10:00:20', 1, 'duration: 1.000 ms  statement: SELECT 1'));

my $json = decode_json(`$cmd -x json -o - $tmp/a.log $tmp/b.log $tmp/c.log`);
my $minute = $json->{per_minute_info}{postgres}{20261208}{10}{'00'}{checkpoint};
is($minute->{distance}, 400, 'Checkpoint distance of a minute found in several files');
is($minute->{estimate}, 600, 'Checkpoint estimate of a minute found in several files');
is($minute->{warning}, 1, 'Checkpoint warnings of a minute');
my ($locks) = map { $_->{locks} } grep { exists $_->{locks} } values %{$json->{normalyzed_info}{postgres}};
is_deeply([ @{$locks}{'count', 'minwait', 'maxwait'} ], [ 2, '1000.000', '5000.000' ], 'Lock wait of a query found in several files');

####
# HTML lists of queries generating temporary files and waiting are limited
####
my @lines = ();
foreach my $t ('a' .. 'j')
{
	push(@lines, line('08 10:00:01', 20, 'temporary file: path "base/pgsql_tmp/pgsql_tmp20.0", size 1000000'));
	push(@lines, "2026-12-08 10:00:01 UTC [20]: user=joe,db=app,app=psql,client=10.0.0.1 STATEMENT:  SELECT * FROM t_$t ORDER BY 1");
	push(@lines, line('08 10:00:02', 20, 'process 20 acquired ShareLock on transaction 1 after 1000.000 ms'));
	push(@lines, "2026-12-08 10:00:02 UTC [20]: user=joe,db=app,app=psql,client=10.0.0.1 STATEMENT:  UPDATE t_$t SET a = 1");
}
write_log('top.log', @lines);
my $html = `$cmd -t 4 -x html -o - $tmp/top.log`;
my %count = ();
$count{$1}++ while ($html =~ /<td id="(queries-(?:generating-most-temporary-files|most-frequent-waiting))-examples-details-rank-\d+">/g);
is($count{'queries-generating-most-temporary-files'}, 4, 'Queries generating the most temporary files limited by --top');
is($count{'queries-most-frequent-waiting'}, 4, 'Most frequent waiting queries limited by --top');
is(`$cmd -t 4 -x html -o - $tmp/c.log | grep -c '<title>pgBadger :: PostgreSQL Log Analyzer</title>'` + 0, 1, 'Default title');
