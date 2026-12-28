use strict;
use warnings;
use Test::More tests => 14;
use File::Temp qw(tempdir);

# Log collectors can add a prefix to the lines of a jsonlog file, truncate
# the long ones or split them on several lines.
my $dir = tempdir(CLEANUP => 1);

sub report
{
	my ($entries, $options) = (@_, '');
	open(my $log, '>>', "$dir/queries.log") or die $!;
	print $log $entries;
	close($log);
	my $txt = `$^X pgbadger -q -f jsonlog -x txt -o - --pid-dir "$dir" $options "$dir/queries.log"`;
	unlink("$dir/queries.log") if ($options !~ /-l /);
	return $txt;
}

my $out = report(<<'LOG');
db-1  | {"timestamp":"2026-01-01 10:00:00 UTC","pid":101,"error_severity":"LOG","message":"duration: 1.000 ms  statement: SELECT 1 FROM t1"}
db-1  | {"timestamp":"2026-01-01 10:00:01 UTC","pid":102,"error_severity":"LOG","message":"duration: 1.000 ms  statement: SELECT 1 FROM t2"}
LOG
like($out, qr/^Number of queries: 2$/m, 'lines with a prefix');

$out = report(<<'LOG');
{"timestamp":"2026-01-01 10:00:00 UTC","pid":101,"error_severity":"LOG","message":"duration: 1.000 ms  statement: SELECT 1 FR
{"timestamp":"2026-01-01 10:00:01 UTC","pid":102,"error_severity":"LOG","message":"duration: 1.000 ms  statement: SELECT 1 FROM next_line"}
{"timestamp":"2026-01-01 10:00:02 UTC","pid":103,"error_severity":"LOG","message":"duration: 1.000 ms  execute s1: INSERT INTO long_detail VALUES ($1)","detail":"parameters: $1 = 'aaa
{"timestamp":"2026-01-01 10:00:03 UTC","pid":104,"error_severity":"LOG","message":"duration: 1.000 ms  statement: SELECT 1 FROM last_line"}
LOG
like($out, qr/^Number of queries: 3$/m, 'entries after a truncated line');
like($out, qr/SELECT 1 FROM next_line;/, 'entry after a truncated query');
like($out, qr/INSERT INTO long_detail/, 'entry with truncated parameters');

$out = report(<<'LOG');
2026-01-01T10:00:00Z {app="db"} {"timestamp":"2026-01-01 10:00:00 UTC","pid":101,"error_severity":"LOG","message":"duration: 1.000 ms  statement: SELECT 1 FR
2026-01-01T10:00:01Z {app="db"} {"timestamp":"2026-01-01 10:00:01 UTC","pid":102,"error_severity":"LOG","message":"duration: 1.000 ms  statement: SELECT 1 FROM t2"}
LOG
like($out, qr/^First query: 2026-01-01 10:00:01$/m, 'entry after a truncated line, prefix with quotes');

$out = report(<<'LOG');
{"timestamp":"2026-01-01 10:00:00 UTC","pid":101,"error_severity":"LOG","message":"duration: 1.000 ms  statement: SELECT \"a\" FROM t1 WHERE b = '{
\"c\": 1}' AND split
_line","backend_type":"client backend"}
{"timestamp":"2026-01-01 10:00:01 UTC","pid":102,"error_severity":"LOG","message":"duration: 1.000 ms  execute s1: SELECT $1, $2","detail":"parameters: $1 = 'first', $2 = 'sec
ond'"}
{"timestamp":"2026-01-01 10:00:02 UTC","pid":103,"error_severity":"ERROR","message":"relation \"t3\" does not exist","statement":"SELECT 1 FR
OM t3"}
LOG
like($out, qr/^Number of queries: 2$/m, 'query split on three lines is counted once');
like($out, qr/AND split_line;/, 'split query is joined without a space');
like($out, qr/SELECT 'first', 'second';/, 'split parameters');
like($out, qr/Statement: SELECT 1 FROM t3$/m, 'split statement of an error');

$out = report(<<'LOG', '--exclude-line audit');
{"timestamp":"2026-01-01 10:00:00 UTC","pid":101,"error_severity":"LOG","message":"duration: 1.000 ms  statement: SELECT 1 FROM t1 WHERE a = 'first'
 AND b = 'audit'
"}
{"timestamp":"2026-01-01 10:00:01 UTC","pid":102,"error_severity":"LOG","message":"duration: 1.000 ms  statement: SELECT 1 FROM t2"}
LOG
like($out, qr/^Number of queries: 1$/m, 'split query with an excluded line');

# File written by containerd, P is for a part of a line and F for the last one.
# Lines of stderr can be written between two parts of a line of stdout.
$out = report(<<'LOG');
2026-01-01T10:00:00.123456789Z stdout P {"timestamp":"2026-01-01 10:00:00 UTC","pid":101,"error_severity":"LOG","message":"duration: 1.000 ms  statement: SELECT 1 FROM split
2026-01-01T10:00:00.123456789Z stderr F {"level":"info","msg":"started"}
2026-01-01T10:00:00.123456789Z stdout F _line"}
2026-01-01T10:00:01.123456789Z stdout F {"timestamp":"2026-01-01 10:00:01 UTC","pid":102,"error_severity":"LOG","message":"duration: 1.000 ms  statement: SELECT 1 FROM t2"}
LOG
like($out, qr/^Number of queries: 2$/m, 'containerd file with a split line');
like($out, qr/FROM split_line;/, 'split query without the containerd prefix');

# The second run starts after the truncated line at the end of the first one.
$out = report(<<'LOG', qq{-l "$dir/last_parsed"});
{"timestamp":"2026-01-01 10:00:00 UTC","pid":101,"error_severity":"LOG","message":"duration: 1.000 ms  execute s1: SELECT $1","detail":"parameters: $1 = 'aaa
{"timestamp":"2026-01-01 10:00:01 UTC","pid":102,"error_severity":"LOG","message":"duration: 1.000 ms  statement: SELECT 1 FROM t1"}
{"timestamp":"2026-01-01 10:00:02 UTC","pid":103,"error_severity":"LOG","message":"duration: 1.000 ms  execute s1: SELECT $1","detail":"parameters: $1 = 'aaa
LOG
like($out, qr/^Number of queries: 3$/m, 'last line is truncated');
$out = report(<<'LOG', qq{-l "$dir/last_parsed"});
{"timestamp":"2026-01-01 10:00:03 UTC","pid":104,"error_severity":"LOG","message":"duration: 1.000 ms  execute s1: SELECT $1","detail":"parameters: $1 = 'aaa
{"timestamp":"2026-01-01 10:00:04 UTC","pid":105,"error_severity":"LOG","message":"duration: 1.000 ms  statement: SELECT 1 FROM t2"}
LOG
like($out, qr/^Number of queries: 2$/m, 'only new entries on the second run');
