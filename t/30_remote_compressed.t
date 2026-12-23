use strict;
use warnings;

use Cwd qw(abs_path);
use File::Copy qw(copy);
use File::Temp qw(tempdir);
use Test::More;

# Parsing of zstd and lz4 log files on a remote host, with and without the
# size of the original file stored in the compressed file.
# See https://github.com/darold/pgbadger/issues/895

my $dir = tempdir(CLEANUP => 1);
my $mock_ssh = abs_path('t/fixtures/mock_ssh');
my $fixture = abs_path('t/fixtures/light.postgres.log.bz2');

# Do not depend on the installed programs: the "compressed" files are copies of
# a bzip2 file and zstd and lz4 are scripts which print the output of the real
# programs, the size is only known when the file name contains "with_size".
my %programs = (
	'zstdcat' => 'exec bunzip2 -c "$1"',
	'lz4cat'  => 'exec bunzip2 -c "$1"',
	'zstd'    => <<'EOF',
echo "# Zstandard Frames: 1"
echo "Compressed Size: 12.8 KiB (13074 B)"
case "$*" in
	*with_size*) echo "Decompressed Size: 115 KiB (117771 B)" ;;
esac
EOF
	'lz4'     => <<'EOF',
size=-
case "$*" in
	*with_size*) size=117771 ;;
esac
echo "     Frame           Type Block Checksum           Compressed         Uncompressed     Ratio"
echo "         1       LZ4Frame   B7I    XXH32                13074 $size         -"
echo
EOF
);
mkdir("$dir/bin") or die "could not create $dir/bin: $!";
foreach my $name (sort keys %programs)
{
	open(my $fh, '>', "$dir/bin/$name") or die "could not write $dir/bin/$name: $!";
	print $fh "#!/bin/sh\n$programs{$name}\n";
	close($fh);
	chmod(0755, "$dir/bin/$name");
}
local $ENV{PATH} = "$dir/bin:$ENV{PATH}";

# Run pgbadger and return the number of queries found and the messages
sub run
{
	my ($args) = @_;

	my $report = "$dir/report.txt";
	unlink($report);
	my $output = `perl pgbadger -q --pid-file '$dir/pgbadger.pid' -o '$report' $args 2>&1`;
	my $content = '';
	if (open(my $fh, '<', $report))
	{
		local $/;
		$content = <$fh>;
		close($fh);
	}
	my ($queries) = $content =~ /^Number of queries: (\d+)/m;

	return ($queries, $output);
}

my ($expected) = run("'$fixture'");
ok($expected, "queries are found in the local file");

foreach my $ext ('zst', 'lz4')
{
	foreach my $name ('with_size', 'unknown')
	{
		my $file = "$dir/$name.log.$ext";
		copy($fixture, $file) or die "could not copy $fixture: $!";

		my %args = (
			'ssh:// URI' => "--ssh-command '$mock_ssh' 'ssh://remote/$file'",
			'--remote-host' => "--ssh-program '$mock_ssh' --remote-host remote '$file'",
		);
		foreach my $mode (sort keys %args)
		{
			my ($queries, $output) = run($args{$mode});
			is($queries, $expected, "$mode: all queries of $name.log.$ext are found");
			is($output, '', "$mode: no error with $name.log.$ext");
		}
	}
}

done_testing();
