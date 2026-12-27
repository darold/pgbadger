use Test::More;
use File::Temp qw(tempdir);

eval { require Text::CSV_XS; 1 }
	or plan skip_all => 'Text::CSV_XS is required for csvlog parsing';

plan tests => 4;

# Since PostgreSQL 14 the last two fields are the leader PID and the query ID.
my $dir = tempdir(CLEANUP => 1);
open(my $csv, '>', "$dir/postgresql.csv") or die $!;
print $csv <<'LOG';
2026-12-27 21:02:50.022 UTC,"postgres","postgres",130,"[local]",6b317cfa.82,1,"SELECT",2026-12-27 21:02:50 UTC,0/0,0,LOG,00000,"duration: 0.161 ms  statement: select 42 as hello;",,,,,,,,,"psql","client backend",,-3688696628780506391
2026-12-27 21:02:50.092 UTC,,,136,,6b317cfa.88,1,,2026-12-27 21:02:50 UTC,124/3,0,LOG,00000,"temporary file: path ""base/pgsql_tmp/pgsql_tmp136.0"", size 344064",,,,,,"select count(*) from (select * from test_table order by id desc) as sorted;",,,"psql","parallel worker",130,67864494603009420
LOG
close($csv);

my $cmd = qq{perl pgbadger -q -f csv -x txt -o - --pid-dir "$dir"};
my $out = `$cmd "$dir/postgresql.csv"`;
like($out, qr/queryid: -3688696628780506391 - select 42/, 'query ID of a client backend');
like($out, qr/queryid: 67864494603009420 - select count/, 'query ID of a parallel worker');

$out = `$cmd --exclude-queryid 67864494603009420 "$dir/postgresql.csv"`;
unlike($out, qr/test_table/, 'exclude the worker by query ID');
like($out, qr/select 42/, 'keep the other query');
