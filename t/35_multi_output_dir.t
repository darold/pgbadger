use strict;
use warnings;
use Test::More tests => 3;
use File::Spec;
use File::Temp qw(tempdir);

# With several -o options and no --outdir, the reports were written into the
# temporary directory, or pgbadger failed when a path was given.

my $pgbadger = File::Spec->rel2abs('pgbadger');
my $log = File::Spec->rel2abs('t/fixtures/stmt_type.log');
my $dir = tempdir(CLEANUP => 1);
mkdir("$dir/$_") foreach ('tmp', 'html', 'json');

my $cmd = "cd $dir && perl $pgbadger -q -f stderr --tempdir $dir/tmp";

`$cmd -o report.html -o report.json $log`;
ok(-s "$dir/report.html" && -s "$dir/report.json", 'reports in the current directory');

`$cmd --extra-files -o html/report.html -o $dir/json/report.json $log`;
ok(-s "$dir/html/report.html" && -s "$dir/json/report.json", 'reports in the given directories');
ok(glob("$dir/html/*/bootstrap.min.css"), 'extra files next to the HTML report');
