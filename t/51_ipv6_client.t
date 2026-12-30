use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);

# The port is removed from the client address, not the end of an IPv6 address.
my $dir = tempdir(CLEANUP => 1);
my @clients = ('2001:db8::10', '192.0.2.10', '[local]');
my $query = 'duration: 1.000 ms  statement: select 1;';

my %line = (
	'csv' => sub {
		my ($host, $port) = @_;
		$host .= ":$port" if ($port);
		return qq{2026-01-01 10:00:00.000 UTC,"u","d",101,"$host",6b317cfa.65,1,"SELECT",2026-01-01 10:00:00 UTC,0/0,0,LOG,00000,"$query",,,,,,,,,"psql","client backend",,0};
	},
	'jsonlog' => sub {
		my ($host, $port) = @_;
		$port = $port ? qq{"remote_port":$port,} : '';
		return qq({"timestamp":"2026-01-01 10:00:00.000 UTC","user":"u","dbname":"d","pid":101,"remote_host":"$host",${port}"error_severity":"LOG","message":"$query"});
	},
	'CloudNativePG' => sub {
		my ($host, $port) = @_;
		$host .= ":$port" if ($port);
		return qq({"logging_pod":"pod","record":{"log_time":"2026-01-01 10:00:00.000 UTC","user_name":"u","database_name":"d","process_id":"101","connection_from":"$host","error_severity":"LOG","message":"$query"}});
	},
	'Azure' => sub {
		my ($host, $port) = @_;
		$host .= ":$port" if ($port);
		return qq({"record_log_time_s":"2026-01-01 10:00:00.000 UTC","record_user_name_s":"u","record_database_name_s":"d","record_process_id_s":"101","record_connection_from_s":"$host","record_application_name_s":"psql","record_error_severity_s":"LOG","record_query_s":"$query"});
	},
);

foreach my $name (sort keys %line)
{
	SKIP: {
		skip 'Text::CSV_XS is required for csvlog parsing', 3
			if ($name eq 'csv' && !eval { require Text::CSV_XS; 1 });

		open(my $log, '>', "$dir/$name.log") or die $!;
		foreach my $client (@clients) {
			print $log $line{$name}->($client, $client eq '[local]' ? '' : 54094), "\n";
		}
		close($log);

		my $format = $name eq 'csv' ? 'csv' : 'jsonlog';
		my $cmd = qq{perl pgbadger -q -f $format -x txt -o - --pid-dir "$dir"};
		my $out = `$cmd "$dir/$name.log"`;
		my ($hosts) = $out =~ /^- Request per host.*?\n(.*?)^- /ms;
		is_deeply([ sort(($hosts || '') =~ /^(\S+) - 1 /mg) ], [ sort @clients ], "$name: clients of the report");

		$out = `$cmd --dbclient 2001:db8::10 "$dir/$name.log"`;
		like($out, qr/^Number of queries: 1$/m, "$name: --dbclient with an IPv6 address");

		$out = `$cmd --exclude-client 2001:db8::10 "$dir/$name.log"`;
		like($out, qr/^Number of queries: 2$/m, "$name: --exclude-client with an IPv6 address");
	}
}

done_testing();
