use strict;
use warnings;
use Test::More;
use JSON::XS;
use File::Temp qw(tempdir);

# With --explode the JSON report of a database must only have the data of this
# database, like its HTML report. The report of postgres has the global
# information and the data of the databases without a report.
my $tmp = tempdir('pgbadger_explode_XXXX', TMPDIR => 1, CLEANUP => 1);

sub run
{
	my ($out, $log, @opt) = @_;

	open(my $fh, '>', "$tmp/in.log") or die $!;
	print $fh $log;
	close($fh);
	is(system($^X, 'pgbadger', '-q', '--pid-dir', $tmp, '-p', '%t [%p]: user=%u,db=%d ',
		'-O', $tmp, '-o', $out, @opt, "$tmp/in.log"), 0, "pgbadger @opt");
}

sub report
{
	open(my $in, '<', "$tmp/$_[0]") or return {};
	local $/;
	return decode_json(scalar <$in>);
}

my $log = <<'EOF';
2026-12-28 10:00:01 UTC [90]: user=,db= LOG:  checkpoint complete: wrote 10 buffers (0.1%); 0 WAL file(s) added, 0 removed, 0 recycled; write=0.100 s, sync=0.010 s, total=0.120 s; sync files=3, longest=0.010 s, average=0.003 s; distance=10 kB, estimate=10 kB
2026-12-28 10:00:02 UTC [91]: user=anna,db=sales LOG:  duration: 1200.000 ms  statement: SELECT a1 FROM orders;
2026-12-28 10:00:03 UTC [91]: user=anna,db=sales LOG:  duration: 1300.000 ms  statement: SELECT a2 FROM orders;
2026-12-28 10:00:04 UTC [92]: user=ben,db=staff LOG:  duration: 1100.000 ms  statement: SELECT b1 FROM salaries;
2026-12-28 10:00:05 UTC [92]: user=ben,db=staff ERROR:  relation "bonus" does not exist at character 15
2026-12-28 10:00:05 UTC [92]: user=ben,db=staff STATEMENT:  SELECT b2 FROM bonus;
EOF
my $sales = qr/orders|"sales"|"anna"/;
my $staff = qr/salaries|bonus|"staff"|"ben"/;

&run('out.json', $log, '-E');
my %json = map { $_ => &report($_ . 'out.json') } ('sales_', 'staff_', '');
my %text = map { $_ => encode_json($json{$_}) } keys %json;
like($text{sales_}, $sales, 'JSON report of a database has its data');
unlike($text{sales_}, $staff, 'but nothing of the other database');
like($text{staff_}, qr/salaries.*bonus|bonus.*salaries/s, 'queries and errors of the other one');
unlike($text{staff_}, $sales, 'without the data of the first one');
unlike($text{''}, qr/$sales|$staff/, 'nothing of them in the report of postgres');
is_deeply([ map { @{$_->{overall_stat}}{'queries_number', 'errors_number'} } @json{'sales_', 'staff_'} ],
	[2, 0, 1, 1], 'totals of each database');
is_deeply([ map { scalar keys %{$json{$_}{checkpoint_info}} ? 1 : 0 } ('sales_', '') ], [0, 1],
	'checkpoints are in the report of postgres');

&run('one.json', $log, '-E', '--dbname', 'staff');
ok(-e "$tmp/staff_one.json" && !-e "$tmp/one.json", 'only the report of the selected database');

&run('err.json', $log, '-E', '-w');
unlike(encode_json(&report('sales_err.json')), $staff, 'no error of the other database');
like(encode_json(&report('staff_err.json')), qr/bonus/, 'error of the database');

&run('inc.json', $log, '-E', '-I');
$log =~ s/2026-12-28/2026-12-29/g;
&run('inc.json', $log, '-E', '-I');
my $day = &report('sales/2026/12/29/inc.json');
is(scalar keys %{$day->{query_history}{seen}}, 2, 'query history of the database');
$day = encode_json($day);
ok($day =~ $sales && $day !~ $staff, 'daily report of a database');

# There is no report for a name with a semicolon
my $entry = '{"timestamp":"2026-12-28 10:00:02.000 UTC","user":"u","dbname":"%s","pid":%d,"session_id":"%d","line_num":1,'
	. '"error_severity":"LOG","message":"duration: 1200.000 ms  statement: SELECT %s FROM t;"}' . "\n";
foreach my $opt ([], [ '--dbname', 'staff', '--dbname', 'old;sales' ])
{
	unlink("$tmp/semi.json");
	&run('semi.json', sprintf($entry x 2, 'old;sales', 91, 91, 'a', 'staff', 92, 92, 'b'), '-E', '-f', 'jsonlog', @$opt);
	like(encode_json(&report('semi.json')), qr/"select a from t;"/, 'its data are in the report of postgres');
	unlike(encode_json(&report('staff_semi.json')), qr/"select a from t;"/, 'and not in the one of another database');
}

done_testing();
