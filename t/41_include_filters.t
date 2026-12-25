use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Temp qw(tempdir);
use JSON::XS;

# Options --include-db, --include-user, --include-appname (or --include-app)
# and --include-client are aliases of --dbname, --dbuser, --appname and
# --dbclient, like --exclude-db, --exclude-user, --exclude-appname and
# --exclude-client (issue #870). The names are compared exactly, without
# case: the names found in the log were used as regex, a database named
# sales.eu was reported with --dbname salesXeu and a name with a [ was a
# fatal error.

my $pgbadger = File::Spec->rel2abs('pgbadger');
my $dir = tempdir(CLEANUP => 1);
my $PREFIX = '%m [%p]: [%l-1] user=%u,db=%d,app=%a,client=%h ';

my $log = "$dir/filters.log";
open(my $o, '>', $log) or die $!;
my $pid = 100;
foreach my $e (['shop', 'alice', 'web', '10.0.0.1'], ['crm', 'bob', 'batch', '10.0.0.2'],
		['sales.eu', 'app.1', 'etl[x]', '10.0.0.3'], ['salesXeu', 'appX1', 'etlx', '10x0x0x3'],
		['db[1', 'user[1', 'misc', '10.0.0.4'])
{
	my ($db, $user, $app, $client) = @$e;
	$pid++;
	printf $o "2025-01-01 10:00:%02d.000 UTC [%d]: [1-1] user=%s,db=%s,app=%s,client=%s LOG:  duration: %d.000 ms  statement: SELECT '%s'\n",
		$pid % 60, $pid, $user, $db, $app, $client, $pid, $db;
}
close($o);

# Return the databases of the queries of the JSON report built with the given options
sub databases
{
	my ($name, @args) = @_;

	my $out = "$dir/$name.json";
	my $ret = system($^X, $pgbadger, '-q', '--pid-dir', $dir, '--prefix', $PREFIX, '-o', $out, @args, $log);
	return "error $ret" if ($ret);
	open(my $fh, '<', $out) or return 'no report';
	my $json = decode_json(do { local $/; <$fh> });
	close($fh);
	return join(' ', sort keys %{$json->{database_info}{postgres} || {}});
}

my %tests = (
	'dbname'  => [['-d', 'crm'], ['--dbname', 'crm'], ['--include-db', 'crm']],
	'dbuser'  => [['-u', 'bob'], ['--dbuser', 'bob'], ['--include-user', 'bob']],
	'appname' => [['-N', 'batch'], ['--appname', 'batch'], ['--include-appname', 'batch'], ['--include-app', 'batch']],
	'client'  => [['-c', '10.0.0.2'], ['--dbclient', '10.0.0.2'], ['--include-client', '10.0.0.2']],
);
foreach my $t (sort keys %tests)
{
	my $i = 0;
	foreach my $args (@{$tests{$t}}) {
		is(databases("$t" . $i++, @$args), 'crm', "@$args");
	}
}

# Several values, in several options or separated by commas
is(databases('multi1', '--include-db', 'shop', '--include-db', 'crm'), 'crm shop', 'several --include-db');
is(databases('multi2', '--include-user', 'alice,bob'), 'crm shop', 'comma separated --include-user');

# Exact comparison of names with regex special characters
is(databases('regex1', '--include-db', 'salesXeu'), 'salesXeu', 'database name with a dot in the log');
is(databases('regex2', '--include-user', 'appX1'), 'salesXeu', 'user name with a dot in the log');
is(databases('regex3', '--include-app', 'etl[x]'), 'sales.eu', 'application name with brackets');
is(databases('regex4', '--include-client', '10x0x0x3'), 'salesXeu', 'client with dots in the log');
is(databases('regex5', '--include-db', 'db[1'), 'db[1', 'database name with a bracket');
is(databases('regex6', '--include-user', 'user[1'), 'db[1', 'user name with a bracket');
is(databases('regex7', '--exclude-user', 'appX1', '--include-db', 'sales.eu,salesXeu'), 'sales.eu', 'excluded user name with a dot in the log');
is(databases('case', '--include-db', 'CRM'), 'crm', 'database names compared without case');

done_testing();
