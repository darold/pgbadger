use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Temp qw(tempdir);

# In incremental mode the daily reports have links to the reports of the
# previous and next days (issue #853). The days having a report are listed in
# file pgbadger_days.js of the output directory, read by the daily reports
# when they are displayed.

my $pgbadger = File::Spec->rel2abs('pgbadger');
my $dir = tempdir(CLEANUP => 1);
my $PREFIX = '%m [%p]: [%l-1] user=%u,db=%d,app=%a,client=%h ';

sub write_log
{
	my ($file, @days) = @_;

	open(my $o, '>', $file) or die $!;
	foreach my $d (@days)
	{
		print $o "$d 10:00:00.000 UTC [100]: [1-1] user=app,db=shop,app=psql,client=10.0.0.5 LOG:  duration: 12.500 ms  statement: SELECT * FROM items WHERE id = 1\n";
		print $o "$d 10:00:01.000 UTC [101]: [1-1] user=app,db=crm,app=psql,client=10.0.0.6 LOG:  duration: 2500.000 ms  statement: SELECT * FROM huge ORDER BY x\n";
	}
	close($o);
}

sub slurp
{
	open(my $fh, '<', shift) or return '';
	my $s = do { local $/; <$fh> };
	close($fh);
	return $s;
}

sub run
{
	my ($outdir, $log, @args) = @_;

	mkdir($outdir);
	return system($^X, $pgbadger, '-q', '-I', '-O', $outdir, '--pid-dir', $dir, '--prefix', $PREFIX, @args, $log);
}

# Three days with a missing day
my $log = "$dir/days1.log";
write_log($log, '2025-01-01', '2025-01-02', '2025-01-04');
my $out = "$dir/out";
is(run($out, $log), 0, 'incremental reports');
is(slurp("$out/pgbadger_days.js"), "var pgbadger_days = ['2025-01-01','2025-01-02','2025-01-04'];\n", 'list of the days having a report');

my $day = slurp("$out/2025/01/02/index.html");
like($day, qr{<script type="text/javascript" src="\.\./\.\./\.\./pgbadger_days\.js"></script>}, 'daily report loads the list of the days');
like($day, qr{var cur = '2025-01-02';}, 'daily report knows its date');
like($day, qr{a\.href = '\.\./\.\./\.\./' \+ day\.replace}, 'links are relative to the root of the reports');
unlike(slurp("$out/2025/week-01/index.html"), qr{pgbadger_days}, 'no day links in weekly reports');
unlike(slurp("$out/index.html"), qr{var cur = }, 'no day links in the global index');

# A new day is added by a second run, the list is updated without rebuilding
# the reports of the previous days
my $log2 = "$dir/days2.log";
write_log($log2, '2025-01-05');
is(run($out, $log2), 0, 'incremental reports of a new day');
is(slurp("$out/pgbadger_days.js"), "var pgbadger_days = ['2025-01-01','2025-01-02','2025-01-04','2025-01-05'];\n", 'list of the days updated');

# Per database reports
my $outE = "$dir/outE";
is(run($outE, $log, '-E'), 0, 'incremental reports per database');
foreach my $db ('shop', 'crm')
{
	is(slurp("$outE/$db/pgbadger_days.js"), "var pgbadger_days = ['2025-01-01','2025-01-02','2025-01-04'];\n", "list of the days of database $db");
	like(slurp("$outE/$db/2025/01/04/index.html"), qr{src="\.\./\.\./\.\./pgbadger_days\.js".*var cur = '2025-01-04';}s, "daily report of database $db has the day links");
}

# Not in reports outside of the incremental mode
my $single = "$dir/single.html";
is(system($^X, $pgbadger, '-q', '--pid-dir', $dir, '--prefix', $PREFIX, '-o', $single, $log), 0, 'report outside of incremental mode');
unlike(slurp($single), qr{pgbadger_days}, 'no day links outside of incremental mode');

done_testing();
