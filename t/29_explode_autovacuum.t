use Test::More tests => 4;
use JSON::XS;
use File::Temp qw(tempdir);

# With --explode the autovacuum information must be stored in the database of
# the table, like the autoanalyze information.

my $tmp = tempdir('pgbadger_vacuum_XXXX', TMPDIR => 1, CLEANUP => 1);
my $prefix = '%t [%p]: [%l-1] user=%u,db=%d,host=%h,app=%a';

foreach my $log (['stderr', "-p '$prefix'", 't/fixtures/pg_vacuums.log.gz'],
	['jsonlog', '', 't/fixtures/pg_vacuums.json.gz'])
{
	my ($fmt, $opt, $file) = @$log;
	`perl pgbadger -q -E -f $fmt $opt -O $tmp -o $fmt.json $file`;
	my $report = decode_json(`cat $tmp/testdb_$fmt.json`);
	is($report->{autovacuum_info}{testdb}{count}, 2094, "Autovacuum count of the database, $fmt");
	is($report->{autoanalyze_info}{testdb}{count}, 1450, "Autoanalyze count of the database, $fmt");
}
