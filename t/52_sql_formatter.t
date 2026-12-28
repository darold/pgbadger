use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);

# All queries of a HTML report are formatted with the same object. The code of
# a function or the string of format() must not be shown in another query.
my $tmp = tempdir('pgbadger_formatter_XXXX', TMPDIR => 1, CLEANUP => 1);
my $prefix = '%t [%p]: user=%u,db=%d ';

# SQL of the boxes of the report, without HTML tags
sub queries
{
	my $lines = shift;

	open(my $log, '>', "$tmp/postgresql.log") or die $!;
	print $log map { "2026-12-28 10:00:0$_ UTC [1]: user=u,db=d LOG:  $lines->[$_]\n" } 0 .. $#$lines;
	close($log);
	my $ret = system($^X, 'pgbadger', '-q', '--pid-dir', $tmp, '-p', $prefix,
		'-o', "$tmp/out.html", "$tmp/postgresql.log");
	is($ret, 0, 'HTML report is built');
	open(my $fh, '<', "$tmp/out.html") or die $!;
	my $html = do { local $/; <$fh> };
	close($fh);
	my @queries = $html =~ /<div[^>]*class="sql[^"]*"[^>]*>(.*?)<\/div>/sg;
	s/<[^>]+>//g, s/\s+/ /g for (@queries);
	return join("\n", @queries);
}

my $sql = queries([
	'AUDIT: SESSION,1,1,DDL,CREATE FUNCTION,FUNCTION,one(),CREATE FUNCTION one() RETURNS int AS $$ return 1 $$ LANGUAGE plpython3u,<not logged>',
	'AUDIT: SESSION,2,1,DDL,CREATE FUNCTION,FUNCTION,two(),CREATE FUNCTION two() RETURNS int AS $$ return 2 $$ LANGUAGE plpython3u,<not logged>',
	'AUDIT: SESSION,3,1,DDL,CREATE FUNCTION,FUNCTION,three(cstring),CREATE FUNCTION three(cstring) RETURNS int LANGUAGE internal AS \'int4in\',<not logged>',
]);
like($sql, qr/FUNCTION one \(\).*\$\$ return 1 \$\$/, 'code of the first function');
like($sql, qr/FUNCTION two \(\).*\$\$ return 2 \$\$/, 'code of the second function');
like($sql, qr/FUNCTION three \(cstring\).*'int4in'/, 'name of an internal function');

$sql = queries([
	'duration: 5000.000 ms  statement: SELECT format($$first$$) FROM t1;',
	'duration: 4000.000 ms  statement: SELECT format($$second$$) FROM t2;',
]);
like($sql, qr/format\(\$\$second\$\$\) FROM t2/, 'string of format() in the second query');
unlike($sql, qr/format\(\$\$first\$\$\) FROM t2/i, 'string of the first query is not shown in the second one');

# Also the operators, they are quoted while the query is formatted
$sql = queries([
	'duration: 5000.000 ms  statement: DROP OPERATOR ~ (integer, integer);',
	'duration: 4000.000 ms  statement: SELECT "~" FROM t2;',
]);
like($sql, qr/SELECT "~" FROM t2/, 'name like an operator of the first query is kept');

# A name that looks like a placeholder is not a value to restore
$sql = queries([
	'duration: 5000.000 ms  statement: SELECT 1 AS "first";',
	'duration: 4000.000 ms  statement: SELECT 2 AS PGFALIAS0;',
]);
like($sql, qr/SELECT 2 AS PGFALIAS0/, 'name like a placeholder is kept');

done_testing();
