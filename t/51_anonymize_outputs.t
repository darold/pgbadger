use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use JSON::XS;

# With --anonymize all outputs must hide the values of the queries.

my $dir = tempdir(CLEANUP => 1);
my $log = 't/fixtures/anonymize.log';

sub slurp
{
	open(my $in, '<', $_[0]) or die "$_[0]: $!";
	local $/;
	return <$in>;
}

sub queries
{
	my $stats = decode_json($_[0]);
	my @queries = map { $_->[2] } map { @$_ } values %{$stats->{top_slowest}};
	push(@queries, map { $_->{query} } map { values %{$_->{samples}} } map { values %$_ } values %{$stats->{normalyzed_info}});
	return @queries;
}

SKIP: {
	eval { require Text::CSV_XS; 1 } or skip('Text::CSV_XS is required for csvlog parsing', 12);

	my $plain = `$^X pgbadger -q --pid-dir $dir -f csv -x json -o - $log`;
	like($plain, qr/1{8}/, 'values are kept without --anonymize');

	# Alone, then between two other reports of the same run
	is(system("$^X pgbadger -q --pid-dir $dir -f csv --anonymize -o $dir/one.json $log"), 0, 'JSON report');
	is(system("$^X pgbadger -q --pid-dir $dir -f csv --anonymize -o $dir/a.html -o $dir/b.json -o $dir/c.txt $log"), 0, 'three reports');
	foreach my $f ('one.json', 'a.html', 'b.json', 'c.txt') {
		unlike(&slurp("$dir/$f"), qr/1{8}|X{12}|x255044|'r','p','v','f','m'/, "no value in $f");
	}

	is(scalar(&queries(&slurp("$dir/one.json"))), scalar(&queries($plain)), 'no query is lost');

	my $dump = "$dir/dump.txt";
	is(system($^X, 'pgbadger', '-q', '--pid-dir', $dir, '-f', 'csv', '--dump-all-queries',
		'--anonymize', '-o', $dump, $log), 0, 'dump queries');
	like(&slurp($dump), qr/update public\.dokumentdata set data=/, 'dump keeps the query');
	unlike(&slurp($dump), qr/1{8}|X{12}|x255044|'r','p','v','f','m'/, 'dump hides query values');
	my $raw = `$^X pgbadger -q --pid-dir $dir -f csv --dump-raw-csv -o $dump $log`;
	like($raw, qr/1{8}/, 'raw CSV keeps the values');
}

# Statement of an error, also in the report limited to the errors, and queries
# with a temporary file or waiting for a lock
open(my $fh, '>', "$dir/in.log") or die $!;
print $fh <<'EOF';
2026-12-24 10:00:00 UTC [100]: user=u,db=d LOG:  duration: 10.000 ms  statement: select x from t where a = 'secret word'
2026-12-24 10:00:01 UTC [100]: user=u,db=d ERROR:  division by zero
2026-12-24 10:00:01 UTC [100]: user=u,db=d STATEMENT:  select 1/0 from t where a = 'secret word'
2026-12-24 10:00:02 UTC [100]: user=u,db=d LOG:  temporary file: path "base/pgsql_tmp/pgsql_tmp100.0", size 900000
2026-12-24 10:00:02 UTC [100]: user=u,db=d STATEMENT:  select * from t where a = 'secret word' order by 1
2026-12-24 10:00:03 UTC [100]: user=u,db=d LOG:  process 100 acquired ShareLock on transaction 5 after 2000.000 ms
2026-12-24 10:00:03 UTC [100]: user=u,db=d STATEMENT:  update t set a = 'secret word' where b = 1
EOF
close($fh);
foreach my $opt ('', '-w', '--prettify-json')
{
	my $before = `$^X pgbadger -q --pid-dir $dir -f stderr $opt -x json -o - $dir/in.log`;
	my $after = `$^X pgbadger -q --pid-dir $dir -f stderr $opt --anonymize -x json -o - $dir/in.log`;
	my $n = () = $before =~ /secret word/g;
	cmp_ok($n, '>=', ($opt eq '-w') ? 1 : 7, "values without --anonymize $opt");
	unlike($after, qr/secret word/, "no value with --anonymize $opt");
	ok(eval { decode_json($after); 1 }, "valid JSON $opt");
	like($after, qr/"statement"\s*:\s*\[\s*"select .*? from t where a = /, "error statement kept $opt");
}

# Reject conflicting options before writing any raw data.
my $out = `$^X pgbadger -q --pid-dir $dir -f stderr --dump-raw-csv --anonymize -o $dir/unused.txt $dir/in.log 2>$dir/err`;
isnt($?, 0, 'raw CSV and --anonymize are incompatible');
is($out, '', 'no CSV written');
like(&slurp("$dir/err"), qr/--anonymize.*--dump-raw-csv/, 'error identifies the two options');

# Query slow then cancelled: its examples are also in the list of the queries
# generating the most cancellation. A number can follow a name and a minus.
open($fh, '>', "$dir/cancel.log") or die $!;
print $fh <<'EOF';
2026-12-24 10:00:00 UTC [100]: user=u,db=d LOG:  duration: 5000.000 ms  statement: select x from "t-1" where a = 'secret word' and b = c-12345678
2026-12-24 10:00:01 UTC [100]: user=u,db=d ERROR:  canceling statement due to statement timeout
2026-12-24 10:00:01 UTC [100]: user=u,db=d STATEMENT:  select x from "t-1" where a = 'secret word' and b = c-12345678
EOF
close($fh);
is(system("$^X pgbadger -q --pid-dir $dir -f stderr -o $dir/p.html -o $dir/p.json -o $dir/p.txt $dir/cancel.log"), 0, 'reports with values');
is(system("$^X pgbadger -q --pid-dir $dir -f stderr --anonymize -o $dir/m.html -o $dir/m.json -o $dir/m.txt $dir/cancel.log"), 0, 'reports without values');
foreach my $x ('html', 'json', 'txt') {
	like(&slurp("$dir/p.$x"), qr/secret word.*12345678/s, "values without --anonymize in $x");
	unlike(&slurp("$dir/m.$x"), qr/secret word|12345678/, "no value of the cancelled query in $x");
}
my ($list) = &slurp("$dir/m.html") =~ /id="queries-generating-most-cancellation"(.*?)<!-- end of queries-generating-most-cancellation -->/s;
like($list, qr/id="query-d-1-1"/, 'the cancelled query keeps its example');
like(&slurp("$dir/m.json"), qr/from \\"t-1\\" where a = \? and b = c-\?/, 'the quoted name is kept in the normalized query');

# A journal stored without --anonymize must also be masked on rebuild.
open($fh, '>>', "$dir/in.log") or die $!;
print $fh "2026-12-24 10:00:04 UTC [100]: user=u,db=d LOG:  AUDIT: SESSION,1,1,DDL,CREATE TABLE,TABLE,app.t,CREATE TABLE app.t (s text default 'sample label');,<not logged>\n";
close($fh);

my $day = "$dir/2026/12/24";
my @cmd = ($^X, 'pgbadger', '-q', '--pid-dir', $dir, '-I', '-O', $dir);
is(system(@cmd, '-f', 'stderr', '-o', 'plain.json', "$dir/in.log"), 0, 'save incremental statistics');
like(&slurp("$day/plain.json"), qr/sample label/, 'journal has a query with a literal');
push(@cmd, '--rebuild', '--anonymize');
is(system(@cmd, '-o', 'out.json'), 0, 'rebuild JSON');
my $json = &slurp("$day/out.json");
like($json, qr/CREATE TABLE app\.t/, 'rebuilt report keeps the journal query');
unlike($json, qr/sample label|secret word/, 'rebuilt report hides the literals');

# In incremental mode the reports share the statistics in memory.
SKIP: {
	eval { require Digest::MD5; 1 } or skip('Digest::MD5 is required for checksums', 4);
	push(@cmd, '--enable-checksum');
	is(system(@cmd, '-o', 'index.html'), 0, 'HTML alone');
	my @alone = sort (&slurp("$day/index.html") =~ /md5: ([a-f0-9]{32})/g);
	ok(@alone, 'query checksums in HTML');
	is(system(@cmd, '-o', 'out.json', '-o', 'index.html'), 0, 'JSON before HTML');
	my @after = sort (&slurp("$day/index.html") =~ /md5: ([a-f0-9]{32})/g);
	is_deeply(\@after, \@alone, 'JSON does not change HTML query checksums');
}

done_testing();
