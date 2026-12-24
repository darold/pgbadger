use strict;
use warnings;
use utf8;
use Test::More;
use File::Temp qw(tempdir);
use JSON::XS;

eval { require Text::CSV_XS; 1 }
	or plan skip_all => 'Text::CSV_XS is required for csvlog parsing';

# UTF-8 letters were encoded twice in the JSON output, except with csvlog.

my $dir = tempdir(CLEANUP => 1);
my $sql = "select 'é € مرحبا «\x{a0}café\x{a0}»'";

my %logs = (
	'stderr' => "2026-12-24 10:00:00 UTC [100]: user=josé,db=d1 LOG:  duration: 10.000 ms  statement: $sql\n",
	'jsonlog' => qq({"timestamp":"2026-12-24 10:00:00.000 UTC","user":"josé","dbname":"d1","pid":100,"error_severity":"LOG",)
		. qq("message":"duration: 10.000 ms  statement: $sql","backend_type":"client backend"}\n),
	'csv' => qq(2026-12-24 10:00:00.000 UTC,"josé","d1",100,"[local]",6b2d.64,1,"SELECT",2026-12-24 10:00:00 UTC,1/1,0,LOG,00000,)
		. qq("duration: 10.000 ms  statement: $sql",,,,,,,,,"psql","client backend",,0\n),
);

foreach my $fmt (sort keys %logs)
{
	open(my $fh, '>:utf8', "$dir/in.log") or die $!;
	print $fh $logs{$fmt};
	close($fh);

	foreach my $opt ('', '--prettify-json')
	{
		my $report = decode_json(`perl pgbadger -q --pid-dir "$dir" -f $fmt $opt -x json -o - "$dir/in.log"`);
		my ($query) = values %{$report->{normalyzed_info}{postgres}};
		is($query->{samples}{'10.000'}{query}, "$sql;", "query with $fmt $opt");
		is_deeply([keys %{$query->{users}}], ['josé'], "user with $fmt $opt");
	}
}

# Errors only
open(my $log, '>:utf8', "$dir/in.log") or die $!;
print $log qq(2026-12-24 10:00:00 UTC [100]: user=josé,db=d1 ERROR:  relation "été" does not exist\n);
close($log);
my $errors = decode_json(`perl pgbadger -q --pid-dir "$dir" -w -f stderr -x json -o - "$dir/in.log"`);
my ($error) = values %{$errors->{error_info}{postgres}};
is($error->{error}[0], 'ERROR:  relation "été" does not exist', 'error message with -w');

sub sample_query
{
	my ($line, $opt) = @_;

	open(my $fh, '>', "$dir/in.log") or die $!;
	print $fh "$line\n";
	close($fh);
	my $report = decode_json(`perl pgbadger -q --pid-dir "$dir" $opt -x json -o - "$dir/in.log"`);
	my ($query) = values %{$report->{normalyzed_info}{postgres}};

	return $query->{samples}{'10.000'}{query};
}

# Return for each query the total duration of its user
sub user_durations
{
	my $logs = shift;

	my $report = decode_json(`perl pgbadger -q --pid-dir "$dir" -x json -o - $logs`);
	my %duration = ();
	foreach my $q (keys %{$report->{normalyzed_info}{postgres}})
	{
		my ($sample) = values %{$report->{normalyzed_info}{postgres}{$q}{samples}};
		$duration{$q} = $report->{user_info}{postgres}{$sample->{user}}{duration};
	}

	return \%duration;
}

my $line = '2026-12-24 10:00:00 UTC [100]: user=u1,db=d1 LOG:  duration: 10.000 ms  statement: select ';

# The bytes of É» alone are valid UTF-8 for another letter, but « is not
is(sample_query("$line'\xabCAF\xc9\xbb'", '-f stderr'), "select '«CAFÉ»';", 'query in LATIN1');

# A csvlog is already decoded, a query with a real Ã© must not become é
is(sample_query(qq(2026-12-24 10:00:00.000 UTC,"u1","d1",100,"[local]",6b2d.64,1,"SELECT",2026-12-24 10:00:00 UTC,1/1,0,LOG,00000,)
	. qq("duration: 10.000 ms  statement: select '\xc3\x83\xc2\xa9'",,,,,,,,,"psql","client backend",,0), '-f csv'), "select 'Ã©';", 'csvlog query that looks encoded twice');

# Letters written as \uXXXX in a JSON log must not be decoded twice
is(sample_query('{"textPayload":"[100]: [1-1] db=d1,user=u1 LOG:  duration: 10.000 ms  statement: select \'\u00ab\u00a0caf\u00e9\u00a0\u00bb\'",'
	. '"logName":"postgres.log","timestamp":"2026-12-24T10:00:00.000Z"}', '-f jsonlog'), "select '«\x{a0}café\x{a0}»';", 'query with \uXXXX letters');

# The same user in a csvlog and in a stderr log, and one whose name looks like it
# when the letters are encoded twice: each query must keep its own user
open(my $csv, '>:utf8', "$dir/in.csv") or die $!;
print $csv qq(2026-12-24 10:00:00.000 UTC,"josé","d1",100,"[local]",6b2d.64,1,"SELECT",2026-12-24 10:00:00 UTC,1/1,0,LOG,00000,)
	. qq("duration: 1.000 ms  statement: select a",,,,,,,,,"psql","client backend",,0\n);
close($csv);
open($log, '>:utf8', "$dir/in.log") or die $!;
print $log "2026-12-24 10:00:00 UTC [100]: user=josé,db=d1 LOG:  duration: 2.000 ms  statement: select b\n",
	"2026-12-24 10:00:01 UTC [100]: user=josÃ©,db=d1 LOG:  duration: 4.000 ms  statement: select c\n";
close($log);
is_deeply(user_durations(qq("$dir/in.csv:csv" "$dir/in.log:stderr")), {'select a;' => 1, 'select b;' => 2, 'select c;' => 4}, 'user of each query with names that look the same');

# The same user next to a letter written as \uXXXX and without it, in both orders
my @cloud = map { qq({"textPayload":"[100]: [1-1] db=d1,user=josé LOG:  duration: $_","logName":"postgres.log","timestamp":"2026-12-24T10:00:00.000Z"}\n) }
	('1.000 ms  statement: select a', '2.000 ms  statement: select b as \u20ac');
foreach my $lines (join('', @cloud), join('', reverse @cloud))
{
	open($log, '>:utf8', "$dir/in.log") or die $!;
	print $log $lines;
	close($log);
	is_deeply([ values %{user_durations(qq(-f jsonlog "$dir/in.log"))} ], [ 3, 3 ], 'user of each query next to \uXXXX');
}

done_testing();
