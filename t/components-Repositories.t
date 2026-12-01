#!/usr/local/cpanel/3rdparty/bin/perl

#                                      Copyright 2024 WebPros International, LLC
#                                                           All rights reserved.
# copyright@cpanel.net                                         http://cpanel.net
# This code is subject to the cPanel license. Unauthorized copying is prohibited.

package test::cpev::blockers;

use FindBin;

use Test2::V0;
use Test2::Tools::Explain;
use Test2::Plugin::NoWarnings;
use Test2::Tools::Exception;

use Test::MockFile 0.032;
use Test::MockModule qw/strict/;

use lib $FindBin::Bin . "/lib";
use Test::Elevate;

use cPstrict;

require $FindBin::Bin . '/../elevate-cpanel';

my $yum      = cpev->new->get_component('Repositories');
my $mock_yum = Test::MockModule->new('Elevate::Components::Repositories');

my $cpev_mock = Test::MockModule->new('cpev');
my @messages_seen;

my $unvetted            = 'UNVETTED';
my $invalid_syntax      = 'INVALID_SYNTAX';
my $rpms_from_unvetted  = 'USE_RPMS_FROM_UNVETTED_REPO';
my $unused_repo_enabled = 'HAS_UNUSED_REPO_ENABLED';
my $duplicate           = 'DUPLICATE_IDS';

my $path_yum_repos_d = '/etc/yum.repos.d';

my $mocked_yum_repos_d = Test::MockFile->dir($path_yum_repos_d);

#mkdir $path_yum_repos_d;
is $yum->_check_yum_repos(), undef, "no blockers when directory is empty";

my %os_hash = (
    alma   => [8],
    cent   => [7],
    cloud  => [ 7, 8 ],
    ubuntu => [20],
);

foreach my $distro ( sort keys %os_hash ) {
    next if $distro eq 'ubuntu';
    foreach my $version ( @{ $os_hash{$distro} } ) {
        set_os_to( $distro, $version );

        ok scalar Elevate::OS::vetted_yum_repo(), 'vetted_yum_repo populated';

        ok( grep( { 'MariaDB103' } Elevate::OS::vetted_yum_repo() ), 'MariaDB103 is a valid repo' );

        ok( ( grep { 'comet-backup'        =~ m/$_/ } Elevate::OS::vetted_yum_repo() ), 'comet-backup is a vetted repo' );
        ok( !( grep { 'comet-backup-extra' =~ m/$_/ } Elevate::OS::vetted_yum_repo() ), 'a repo that merely starts with comet-backup is not vetted' );
    }
}

my $mock_vetted_repo = Test::MockFile->file( "$path_yum_repos_d/MariaDB103.repo" => q[MariaDB103] );

note "Testing unvetted repo";

mkdir $path_yum_repos_d;

is $yum->_check_yum_repos(), {}, "no blockers when directory is empty";

my $mock_unknown_repo = Test::MockFile->file( "$path_yum_repos_d/Unknown.repo" => <<'EOS' );
[MyRepo]
enabled=1
EOS

my $mock_pkgmgr = Test::MockModule->new( ref Elevate::PkgMgr::instance() );
$mock_pkgmgr->redefine(
    _pkgmgr                    => '/usr/bin/yum',
    get_installed_pkgs_in_repo => sub { return (); },
);

my $mock_json = Test::MockModule->new('Cpanel::JSON');
$mock_json->redefine( 'Dump' => 'foo' );
is $yum->_check_yum_repos() => { $unused_repo_enabled => 1, $unvetted => 1 }, "Using an unknown enabled repo detected";
$mock_pkgmgr->redefine(
    get_installed_pkgs_in_repo => sub { return ('foo'); },
);
is $yum->_check_yum_repos() => { $unvetted => 1, $rpms_from_unvetted => 1 }, "Using an unknown enabled repo with installed packages detected";
is $yum->{_yum_repos_unsupported_with_packages}[0],
  {
    'name' => 'MyRepo',
    'info' => {
        name         => 'MyRepo',
        path         => "$path_yum_repos_d/Unknown.repo",
        num_packages => 1,
        packages     => ['foo'],
    },
  },
  "Names and JSON data of repos are recorded in object";

$mock_pkgmgr->redefine(
    get_installed_pkgs_in_repo => sub { return (); },
);

$mock_unknown_repo->contents('# whatever');
is $yum->_check_yum_repos(), {}, "no repo set";

$mock_unknown_repo->contents(<<EOS);
[MyRepo]
enabled=0
EOS
is $yum->_check_yum_repos(), { $unvetted => 1 }, "Using an unknown disabled repo";

$mock_unknown_repo->contents(<<EOS);
[MyRepo]
enabled=0

[Another]
enabled=1
EOS

is(
    $yum->_check_yum_repos(), { $unvetted => 1, $unused_repo_enabled => 1 },
    "Using unknown repo with mixed disabled / enabled"
);

note "Plain-string vetted repo IDs match exactly, not as substrings (RE-1691)";

$mock_unknown_repo->contents("[cr]\nenabled=1\n");
is $yum->_check_yum_repos(), {}, "exact plain-string repo ID 'cr' is vetted";

foreach my $id (qw{crowdsec mycrazy-repo database}) {
    $mock_unknown_repo->contents("[$id]\nenabled=1\n");
    is $yum->_check_yum_repos(), { $unvetted => 1, $unused_repo_enabled => 1 }, "'$id' is not vetted just because it contains a vetted plain-string ID";
}

# Stock repo IDs captured from the official centos:7 and almalinux:8/9 images.
my %stock_repo_ids = (
    'cent 7' => [
        qw{base updates extras centosplus cr fasttrack c7-media base-source updates-source extras-source centosplus-source base-debuginfo},
        qw{C7.0.1406-base C7.8.2003-updates C7.8.2003-extras C7.8.2003-centosplus C7.8.2003-fasttrack},
    ],
    'alma 8' => [qw{baseos appstream extras powertools baseos-source appstream-source extras-source powertools-source baseos-debuginfo appstream-debuginfo extras-debuginfo powertools-debuginfo}],
    'alma 9' => [qw{baseos appstream extras crb baseos-source appstream-source extras-source crb-source baseos-debuginfo appstream-debuginfo extras-debuginfo crb-debuginfo}],
);
foreach my $os ( sort keys %stock_repo_ids ) {
    set_os_to( split ' ', $os );
    $mock_unknown_repo->contents( join "\n", map { "[$_]\nenabled=1\n" } $stock_repo_ids{$os}->@* );
    is $yum->_check_yum_repos(), {}, "$os: stock repo IDs and their -source/-debuginfo siblings raise no blockers";
}

# TuxCare alt-common-release repo IDs (see t/components-ELS.t); they must stay vetted.
$mock_unknown_repo->contents( join "\n", map { "[$_]\nenabled=1\n" } qw{alt-common alt-common-rollout-1 alt-common-rollout-12 alt-common-rollout-1-bypass} );
is $yum->_check_yum_repos(), {}, "alt-common and its rollout/bypass slots are vetted";

foreach my $id (qw{alt-common-foo myalt-common alt-common-rollout-x}) {
    $mock_unknown_repo->contents("[$id]\nenabled=1\n");
    is $yum->_check_yum_repos(), { $unvetted => 1, $unused_repo_enabled => 1 }, "'$id' is not vetted by the alt-common pattern";
}

# Repo IDs from TuxCare's els-{python,nodejs,ruby,php}-release packages, as
# captured from a CloudLinux 8 server (see t/components-ELS.t).
my @els_repo_ids = (
    ( map { ( "alt-$_", "alt-$_-els-rollout-1", "alt-$_-els-rollout-12", "alt-$_-els-rollout-1-bypass" ) } qw{python nodejs ruby} ),
    qw{php-els alt-php-els-rollout-1 alt-php-els-rollout-12 alt-php-els-rollout-1-bypass},
);
foreach my $os ( [ 'cent', 7 ], [ 'cloud', 7 ], [ 'alma', 8 ], [ 'cloud', 8 ] ) {
    set_os_to(@$os);
    $mock_unknown_repo->contents( join "\n", map { "[$_]\nenabled=1\n" } @els_repo_ids );
    is $yum->_check_yum_repos(), {}, "@$os: the TuxCare ELS repos and their rollout/bypass slots are vetted";
}

foreach my $id (qw{alt-python-foo alt-perl alt-python-rollout-1 alt-python-els alt-php alt-php-els php-els-rollout-1 myphp-els alt-php-els-rollout-x}) {
    $mock_unknown_repo->contents("[$id]\nenabled=1\n");
    is $yum->_check_yum_repos(), { $unvetted => 1, $unused_repo_enabled => 1 }, "'$id' is not vetted by the TuxCare ELS patterns";
}

$mock_unknown_repo->contents("[cr ]\nenabled=1\n");
is $yum->_check_yum_repos(), {}, "trailing whitespace in a section header is ignored";

$mock_unknown_repo->contents("[epel-testing]\nenabled=1\n");
is $yum->_check_yum_repos(), {}, "qr// entries still match";

$mock_unknown_repo->unlink;

note "Testing invalid syntax in repo";

$mock_unknown_repo->unlink;
$mock_vetted_repo->contents(<<'EOS');
[MariaDB102]
name = MariaDB102
baseurl = http://yum.mariadb.org/10.2/c$releasever-$basearch
enabled=1
EOS

is $yum->_check_yum_repos(), {}, q[vetted repo with valid syntax using $ in url];

$mock_vetted_repo->contents(<<'EOS');
[MariaDB102]
name = MariaDB102
baseurl = http://yum.mariadb.org/10.2/c\$releasever-$basearch
enabled=1
EOS

is $yum->_check_yum_repos(), { $invalid_syntax => 1 }, q[vetted repo with invalid syntax using a \$ in url];

$mock_vetted_repo->contents(<<'EOS');
[MariaDB102]
name = MariaDB102
#baseurl = http://yum.mariadb.org/10.2/c\$releasever-$basearch
# this is now fixed just here
baseurl = http://yum.mariadb.org/10.2/c$releasever-$basearch
enabled=1
EOS
is $yum->_check_yum_repos(), {}, q[vetted repo with invalid syntax in a comment is ignored];

$mock_vetted_repo->contents(<<'EOS');
[MariaDB102]
name = MariaDB102
baseurl = http://yum.mariadb.org/10.2/c$releasever-$basearch # and not \$var
enabled=1
EOS
is $yum->_check_yum_repos(), {}, q[vetted repo with invalid syntax in a comment is ignored];

$mock_vetted_repo->contents(<<'EOS');
[MariaDB102]
name = MariaDB102
baseurl = http://yum.mariadb.org/10.2/c\$releasever-\$basearch
enabled=1

[MariaDB103]
baseurl = http://yum.mariadb.org/10.3/c$releasever-$basearch
enabled=1
EOS
is $yum->_check_yum_repos(), { $invalid_syntax => 1 }, q[vetted repo with invalid syntax followed by valid syntax -> error];

my $invalid_synax = <<'EOS';
[Unknown]
name = xyz
baseurl = http://get.it/at/\$v1/\$v2
enabled=1
EOS

$mock_vetted_repo->contents(q[whatever]);
$mock_unknown_repo->contents($invalid_synax);

is $yum->_check_yum_repos(), { $unvetted => 1, $unused_repo_enabled => 1 }, "syntax errors in unknown repo are ignored";

my $valid_syn_acks = "[cr]\r\nname=MicroSoft Bob\r\nbaseurl=http://win.doze/gates/\\\$v1/\\\$v2\r\nenabled=1\r\n";
$mock_pkgmgr->redefine(
    get_installed_pkgs_in_repo => sub { return ( 'solitaire.exe', 1 ); },
);
$mock_vetted_repo->contents($valid_syn_acks);
$mock_unknown_repo->contents($invalid_synax);
is $yum->_check_yum_repos() => { $unvetted => 1, $rpms_from_unvetted => 1, $invalid_syntax => 1 }, "syntax errors and unvetted repos w/installed RPMs are both reported";

undef $mock_unknown_repo;

my $mock_base_repo = Test::MockFile->file("$path_yum_repos_d/CentOS-Base.repo");
$mock_base_repo->contents(<<'EOS');
[base]
name=CentOS-$releasever - Base
baseurl=https://vault.centos.org/7.9.2009/os/$basearch
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-CentOS-7
EOS

$mock_vetted_repo->contents(<<'EOS');
[MariaDB102]
name=MariaDB102
baseurl=http://yum.mariadb.org/10.2/c$releasever-$basearch
enabled=1
EOS

is $yum->_check_yum_repos(), {}, q[No duplicate IDs found];

my $mock_duplicate_repo = Test::MockFile->file("$path_yum_repos_d/MariaDB106.repo");
$mock_duplicate_repo->contents(<<'EOS');
[MariaDB102]
name=MariaDB102
baseurl=http://yum.mariadb.org/10.2/c$releasever-$basearch
enabled=1

[base]
name=CentOS-$releasever - Base
baseurl=https://vault.centos.org/7.9.2009/os/$basearch
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-CentOS-7
EOS

is $yum->_check_yum_repos(), { $duplicate => 1, }, q[Duplicate IDs found when a repo with duplicate IDs exists];

is $yum->{_duplicate_repoids}, { 'MariaDB102' => '/etc/yum.repos.d/MariaDB106.repo', 'base' => '/etc/yum.repos.d/MariaDB106.repo' }, q[Expected duplicate IDs found] or diag explain $yum->{_duplicate_repoids};

{
    note "Testing the stock cloudlinux.repo that every commercial CloudLinux install ships";

    $mock_vetted_repo->unlink;
    $mock_base_repo->unlink;
    $mock_duplicate_repo->unlink;

    # Trimmed from the cloudlinux.repo that cloudlinux-release owns.  Each
    # release ships its own, and the two differ, so drive both rather than one
    # under a label for the other.  In each the
    # [cloudlinux-$basearch-server-$releasever] stanza is the only enabled one,
    # _check_yum_repos() sees the section header before yum expands it, and the
    # -source and -debuginfo siblings are spelled out with the arch and release
    # already substituted.
    my %stock_cloudlinux_repo = (
        7 => <<'EOS',
[cloudlinux-$basearch-server-$releasever]
name=CloudLinux $releasever - Updates
mirrorlist=https://repo.cloudlinux.com/cloudlinux/mirrorlists/cl-mirrors/cloudlinux-$basearch-server-$releasever
enabled=1
gpgcheck=1

[cloudlinux-base]
name=CloudLinux-$releasever - Base
baseurl=http://repo.cloudlinux.com/cloudlinux/$releasever/os/$basearch/
enabled=0
gpgcheck=1

[cloudlinux-x86_64-server-7-source]
name=CloudLinux-$releasever - source
baseurl=http://repo.cloudlinux.com/cloudlinux/$releasever/os/Sources/
enabled=0
gpgcheck=1

[cloudlinux-x86_64-server-7-debuginfo]
name=CloudLinux-$releasever - debuginfo
baseurl=http://repo.cloudlinux.com/cloudlinux/7/debug/$basearch/
enabled=0
gpgcheck=1
EOS
        8 => <<'EOS',
[cloudlinux-$basearch-server-$releasever]
name=CloudLinux $releasever - Updates
mirrorlist=https://repo.cloudlinux.com/cloudlinux/mirrorlists/cl-mirrors/cloudlinux-$basearch-server-$releasever
enabled=1
gpgcheck=1

[cloudlinux-updates-testing]
name=CloudLinux $releasever - Updates Testing
baseurl=https://repo.cloudlinux.com/cloudlinux/$releasever/updates-testing/$basearch/
enabled=0
gpgcheck=1

[cloudlinux-x86_64-server-8-source]
name=CloudLinux $cloudlinux_releasever - Source
baseurl=https://repo.cloudlinux.com/cloudlinux/$cloudlinux_releasever/cloudlinux-x86_64-server-8/Source/
enabled=0
gpgcheck=1

[cloudlinux-x86_64-server-8-debuginfo]
name=CloudLinux $cloudlinux_releasever - debuginfo
baseurl=https://repo.cloudlinux.com/cloudlinux/$cloudlinux_releasever/cloudlinux-x86_64-server-8/debug/$basearch/
enabled=0
gpgcheck=1
EOS
    );

    my $mock_cloudlinux_repo = Test::MockFile->file( "$path_yum_repos_d/cloudlinux.repo" => $stock_cloudlinux_repo{7} );

    foreach my $version ( 7, 8 ) {
        set_os_to( 'cloud', $version );
        $mock_cloudlinux_repo->contents( $stock_cloudlinux_repo{$version} );
        is $yum->_check_yum_repos(), {}, "CloudLinux $version: the stock cloudlinux.repo raises no blockers";
        is $yum->{_yum_repos_to_disable}, [], "CloudLinux $version: the stock cloudlinux.repo is left enabled";
    }

    # CPANEL-54373: clmirror.repo and the CLN tooling write the expanded id,
    # and the OS packages really are installed from it.
    $mock_cloudlinux_repo->contents(<<'EOS');
[cloudlinux-x86_64-server-7]
name=CloudLinux 7 - Updates
baseurl=https://clmirror.cpanel.net/cloudlinux-x86_64-server-7/
enabled=1
gpgcheck=1
EOS

    $mock_pkgmgr->redefine(
        get_installed_pkgs_in_repo => sub { return qw{dnf pciutils}; },
    );

    set_os_to( 'cloud', 7 );
    is $yum->_check_yum_repos(), {}, "CloudLinux 7: the expanded cloudlinux-x86_64-server-7 id is vetted with packages installed from it";

    $mock_pkgmgr->redefine(
        get_installed_pkgs_in_repo => sub { return (); },
    );

    # _yum_is_stable below picks its transaction directory from the package
    # manager, and only mocks the dnf one, so hand it back a dnf based OS.
    set_os_to( 'cloud', 8 );
}

# Now we've tested the caller, let's test the code.
{
    note "Testing _yum_is_stable";
    my $errors         = 'The yum operation has failed';
    my %ssystem_status = (
        '/usr/bin/yum'                                                    => 1,
        Elevate::Components::Repositories::YUM_COMPLETE_TRANSACTION_BIN() => 1,
        Elevate::Components::Repositories::FIX_RPM_SCRIPT()               => 1,
    );
    my $ssystem_stderr = ['The yum operation has failed'];

    clear_messages_seen();

    my $run_mock = Test::MockModule->new('Elevate::Roles::Run');
    $run_mock->redefine(
        ssystem_capture_output => sub {
            my $pgm = $_[1];
            note "Trying to run $pgm";
            return {
                status => exists $ssystem_status{$pgm} ? $ssystem_status{$pgm} : 0,
                stderr => $ssystem_stderr,
                stdout => '',
            };
        },
    );

    my $error_msg = <<~'EOS';
    '/usr/bin/yum makecache' failed to return cleanly. This could be due to a temporary mirror problem, or it could indicate a larger issue, such as a broken repository. Since this script relies heavily on yum, you will need to address this issue before upgrading.

    If you need assistance, open a ticket with cPanel Support, as outlined here:

    https://docs.cpanel.net/knowledge-base/technical-support-services/how-to-open-a-technical-support-ticket/
    EOS

    like(
        $yum->_yum_is_stable(),
        {
            id  => q[Elevate::Components::Repositories::YumMakeCacheError],
            msg => qr/'\/usr\/bin\/yum makecache' failed to return cleanly/,
        },
        "Repositories is not stable and emits STDERR output (but does not exit non-zero)"
    );
    message_seen( 'WARN',  "Initial run of \"yum makecache\" failed: $errors" );
    message_seen( 'WARN',  "Running \"yum clean all\" in an attempt to fix yum" );
    message_seen( 'WARN',  "Errors encountered running \"yum clean all\": $ssystem_stderr" );
    message_seen( 'ERROR', $error_msg );
    message_seen( 'ERROR', $errors );
    no_messages_seen();
    $ssystem_stderr = [];

    $mock_yum->redefine( is_check_mode => 1 );

    my @mocked;
    push @mocked, Test::MockFile->dir('/var/lib/dnf');

    like(
        $yum->_yum_is_stable(),
        {
            id  => q[Elevate::Components::Repositories::YumDirUnreadable],
            msg => qr/Could not read directory/,
        },
        "/var/lib/dnf is missing."
    );
    message_seen( 'ERROR' => q{Could not read directory /var/lib/dnf: No such file or directory} );

    mkdir '/var/lib/dnf';
    push @mocked, Test::MockFile->file( '/var/lib/dnf/transaction-all.12345', 'aa' );
    is( $yum->_yum_is_stable(), 0, "There is an outstanding transaction, check mode." );
    message_seen( 'WARN', 'There are unfinished yum transactions remaining.' );
    message_seen( 'WARN', 'Unfinished yum transactions detected. Elevate will execute /usr/sbin/yum-complete-transaction --cleanup-only during upgrade' );
    no_messages_seen();

    $mock_yum->redefine( is_check_mode => 0 );
    my $mock_yct_bin = Test::MockFile->file( Elevate::Components::Repositories::YUM_COMPLETE_TRANSACTION_BIN() );

    like(
        $yum->_yum_is_stable(),
        {
            id  => qr/Elevate::Components::Repositories/,
            msg => qr/You must install the yum-utils package/,
        },
        "There is an outstanding transaction, start mode. And yum-complete-transaction is missing."
    );
    message_seen( 'WARN',  'There are unfinished yum transactions remaining.' );
    message_seen( 'ERROR', qr/Elevation Blocker detected/ );
    no_messages_seen();

    # Make it exist but not be executable
    $mock_yct_bin->contents('stuff');
    $mock_yct_bin->chmod(0644);

    like(
        $yum->_yum_is_stable(),
        {
            id  => qr/Elevate::Components::Repositories/,
            msg => qr/You must install the yum-utils package/,
        },
        "There is an outstanding transaction, start mode. And yum-complete-transaction not executable."
    );
    message_seen( 'WARN',  'There are unfinished yum transactions remaining.' );
    message_seen( 'ERROR', qr/Elevation Blocker detected/ );
    no_messages_seen();

    # Make it executable, but  fail when run
    $mock_yct_bin->chmod(0755);

    note explain \%ssystem_status;

    like(
        $yum->_yum_is_stable(),
        {
            id  => qr/Elevate::Components::Repositories/,
            msg => "Errors encountered running " . $mock_yct_bin->path() . ": $ssystem_stderr",
        },
        "There is an outstanding transaction, start mode. And yum-complete-transaction fails."
    );
    message_seen( 'WARN',  'There are unfinished yum transactions remaining.' );
    message_seen( 'INFO',  'Cleaning up unfinished yum transactions.' );
    message_seen( 'ERROR', qr/Elevation Blocker detected/ );
    no_messages_seen();

    $ssystem_status{ Elevate::Components::Repositories::YUM_COMPLETE_TRANSACTION_BIN() } = 0;

    like(
        $yum->_yum_is_stable(),
        {
            id  => qr/Elevate::Components::Repositories/,
            msg => "Errors encountered running " . Elevate::Components::Repositories::FIX_RPM_SCRIPT() . ": $ssystem_stderr",
        },
        "There is an outstanding transaction, start mode. And the fix rpm script failed"
    );
    message_seen( 'WARN',  'There are unfinished yum transactions remaining.' );
    message_seen( 'INFO',  'Cleaning up unfinished yum transactions.' );
    message_seen( 'ERROR', qr/Elevation Blocker detected/ );
    no_messages_seen();

    $ssystem_status{ Elevate::Components::Repositories::FIX_RPM_SCRIPT() } = 0;

    is( $yum->_yum_is_stable(), 0, "There is an outstanding transaction, start mode. And nothing fails." );
    message_seen( 'WARN', 'There are unfinished yum transactions remaining.' );
    message_seen( 'INFO', 'Cleaning up unfinished yum transactions.' );
    no_messages_seen();

    unlink '/var/lib/dnf/transaction-all.12345';
    is( $yum->_yum_is_stable(), 0, "No outstanding yum transactions are found. we're good to go!" );
    no_messages_seen();
}

{
    note 'Testing pacakges installed without associated repos blocker';

    my $stdout = <<'EOS';
Loaded plugins: fastestmirror, universal-hooks
Loading mirror speeds from cached hostfile
 * cpanel-addons-production-feed: 184.94.196.92
 * epel: mirror.compevo.com
Extra Packages
build.noarch                                      20161128-233.1.234.cpanel
                                                                       @cp-dev-tools
build-mkbaselibs.noarch                           20161128-233.1.234.cpanel
                                                                       @cp-dev-tools
cp-dev-tools-release.noarch                       1-3.3.cpanel         installed
cpanel-3rdparty-bin.noarch                        108.1-1.cp108~el7    installed
cpanel-ace-editor.noarch                          1.3.1-1.cp108~el7    installed
cpanel-analog.x86_64                              6.0-1.cp108~el7      installed
cpanel-angular-chosen.noarch                      1.4.0-1.cp108~el7    installed
cpanel-angular-growl-2.noarch                     0.7.3-1.cp108~el7    installed
cpanel-angular-minicolors.noarch                  0.0.11-1.cp108~el7   installed
cpanel-angular-ui-bootstrap.noarch                1.2.5-1.cp108~el7    installed
cpanel-angular-ui-bootstrap-devel.noarch          1.2.5-1.cp108~el7    installed
cpanel-angular-ui-scroll.noarch                   1.6.1-1.cp108~el7    installed
cpanel-angularjs.noarch                           1.4.4-1.cp108~el7    installed
cpanel-awstats.noarch                             7.8-1.cp108~el7      installed
cpanel-banners-plugin.noarch                      1.0.0-9.16.2.cpanel  installed
cpanel-bindp.x86_64                               1.0.0-1.cp108~el7    installed
cpanel-boost.x86_64                               1.80-1.cp110~el7     installed
cpanel-boost-program-options.x86_64               1.80-1.cp110~el7     installed
cpanel-bootstrap.noarch                           3.1.1-2.cp108~el7    installed
cpanel-bootstrap-devel.noarch                     3.1.1-2.cp108~el7    installed
cpanel-bootstrap-rtl.noarch                       0.9.16-1.cp108~el7   installed
cpanel-bootstrap-rtl-devel.noarch                 0.9.16-1.cp108~el7   installed
cpanel-bootstrap5.noarch                          5.1.3-1.cp108~el7    installed
EOS

    my @stdout_lines = split "\n", $stdout;

    my $run_mock = Test::MockModule->new('Elevate::Roles::Run');
    $run_mock->redefine(
        ssystem_hide_and_capture_output => sub {
            my $pgm = $_[1];
            note "Trying to run $pgm";
            return {
                status => 0,
                stdout => \@stdout_lines,
            };
        },
    );

    like(
        $yum->_blocker_packages_installed_without_associated_repo(),
        {
            id  => 'Elevate::Components::Repositories::_blocker_packages_installed_without_associated_repo',
            msg => qr/There are packages installed that do not have associated repositories/,
        },
        'Packages installed without an associated repo',
    );

    message_seen( 'ERROR', qr/There are packages installed that do not have associated repositories/ );

    @stdout_lines = ();

    is(
        $yum->_blocker_packages_installed_without_associated_repo(),
        undef,
        'No packages installed without an associated repo',
    );

    @stdout_lines = (
        'Extra Packages',
        'backup-tool.x86_64    1.0-1    installed',
    );

    is(
        $yum->_blocker_packages_installed_without_associated_repo(),
        undef,
        'Comet Backup backup-tool is an expected extra package',
    );

    @stdout_lines = (
        'Extra Packages',
        'backup-toolkit.x86_64    1.0-1    installed',
    );

    like(
        $yum->_blocker_packages_installed_without_associated_repo(),
        { msg => qr/backup-toolkit/ },
        'A package that merely starts with backup-tool still blocks',
    );

    message_seen( 'ERROR', qr/backup-toolkit/ );

    no_messages_seen();
}

{
    note 'Testing _blocker_yum_conf_missing_plugins';

    my $mock_file_slurper = Test::MockModule->new('File::Slurper');
    $mock_file_slurper->redefine(
        read_text => sub { die "do not call this yet\n"; },
    );

    foreach my $distro ( sort keys %os_hash ) {
        foreach my $version ( @{ $os_hash{$distro} } ) {
            next if $distro eq 'cloud' && $version == 7;
            set_os_to( $distro, $version );
            is( $yum->_blocker_yum_conf_missing_plugins(), undef, "Check is a noop for $distro $version" );
        }
    }

    set_os_to( 'cloud', 7 );

    $mock_file_slurper->redefine(
        read_text => sub {
            return get_yum_conf_contents();
        },
    );

    is( $yum->_blocker_yum_conf_missing_plugins(), undef, 'No warnings given when yum.conf contains plugins=1' );
    no_messages_seen();

    $mock_file_slurper->redefine(
        read_text => sub {
            my $contents   = get_yum_conf_contents();
            my @lines      = grep { $_ !~ m/^plugins/ } split "\n", $contents;
            my $no_plugins = join "\n", @lines;
            $no_plugins .= "\n";
            return $no_plugins;
        },
    );

    $mock_yum->redefine(
        is_check_mode => 1,
    );

    is( $yum->_blocker_yum_conf_missing_plugins(), undef, 'Warning given in check mode when plugins line is missing from yum.conf' );
    message_seen( WARN => qr/Plugins are required in order for yum to/ );
    no_messages_seen();

    $mock_yum->redefine(
        is_check_mode => 0,
    );

    my $fixed_contents;
    $mock_file_slurper->redefine(
        write_text => sub {
            $fixed_contents = $_[1];
            return;
        },
    );

    is( $yum->_blocker_yum_conf_missing_plugins(), undef, 'Warning given in start mode when plugins line is missing from yum.conf' );
    message_seen( WARN => qr/ELevate will attempt to autofix this issue before starting/ );
    no_messages_seen();
    like( $fixed_contents, qr/plugins=1/, '_autofix_yum_conf was able to add plugins=1 to yum.conf' );

    $fixed_contents = '';
    $mock_file_slurper->redefine(
        read_text => sub {
            my $contents = get_yum_conf_contents();
            my @lines    = map {
                my $line = $_;
                $line = 'plugins=oops' if $_ =~ m/^plugins/;
                $line;
            } split "\n", $contents;
            my $no_plugins = join "\n", @lines;
            $no_plugins .= "\n";
            return $no_plugins;
        },
    );

    is( $yum->_blocker_yum_conf_missing_plugins(), undef, 'Warning given in start mode when plugins is not enabled in yum.conf' );
    message_seen( WARN => qr/ELevate will attempt to autofix this issue before starting/ );
    no_messages_seen();
    like( $fixed_contents, qr/plugins=1/, '_autofix_yum_conf was able to modify plugins value to 1 in yum.conf' );

    $fixed_contents = '';
    $mock_file_slurper->redefine(
        read_text => sub {
            my $contents   = get_yum_conf_contents();
            my @lines      = grep { $_ !~ m/^plugins/ && $_ !~ m/^\[main\]/ } split "\n", $contents;
            my $no_plugins = join "\n", @lines;
            $no_plugins .= "\n";
            return $no_plugins;
        },
    );

    like(
        $yum->_blocker_yum_conf_missing_plugins(),
        {
            id  => 'Elevate::Components::Repositories::_blocker_yum_conf_missing_plugins',
            msg => qr{ELevate was unable to autofix '/etc/yum.conf'},
        },
        'Blocker given in start mode when _autofix_yum_conf fails to fix yum.conf'
    );
    message_seen( WARN  => qr/ELevate will attempt to autofix this issue before starting/ );
    message_seen( ERROR => qr{ELevate was unable to autofix '/etc/yum.conf'} );
    no_messages_seen();
}

{
    note 'Testing _remove_cpaddons_repo';

    my $repo_file      = '/etc/yum.repos.d/cPAddons.repo';
    my $mock_repo_file = Test::MockFile->file( $repo_file, 'mocked' );

    my %os_hash = (
        cent => 7,
        alma => 8,
    );
    foreach my $distro ( sort keys %os_hash ) {
        set_os_to( $distro, $os_hash{$distro} );
        try_ok { $yum->_remove_cpaddons_repo } "Lives okay";
        ok( -e $repo_file, "Repo file is NOT removed when cpaddons are supported" );
    }

    set_os_to_almalinux_9();

    try_ok { $yum->_remove_cpaddons_repo } "Lives okay";
    ok( !-e $repo_file, "Repo file is removed when cpaddons are NOT supported" );
}

{
    note 'Testing Ubuntu';

    set_os_to( 'ubuntu', 20 );
    is( $yum->check(), 1, 'The Repository blocker is skipped for apt based systems' );
    is(
        $yum->pre_distro_upgrade(),
        undef,
        'The Repository pre_distro_upgrade changes are skipped for apt based systems'
    );
}

sub get_yum_conf_contents {
    my $contents = <<'EOF';
[main]
exclude=courier* dovecot* exim* filesystem httpd* mod_ssl* mydns* nsd* p0f php* proftpd* pure-ftpd* spamassassin*
tolerant=1
errorlevel=1
cachedir=/var/cache/yum/$basearch/$releasever
keepcache=0
debuglevel=2
logfile=/var/log/yum.log
exactarch=1
obsoletes=1
gpgcheck=1
plugins=1
installonly_limit=5
bugtracker_url=http://bugs.centos.org/set_project.php?project_id=23&ref=http://bugs.centos.org/bug_report_page.php?category=yum
distroverpkg=centos-release
fastestmirror=1


#  This is the default, if you make this bigger yum won't see if the metadata
# is newer on the remote and so you'll "gain" the bandwidth of not having to
# download the new metadata and "pay" for it by yum not having correct
# information.
#  It is esp. important, to have correct metadata, for distributions like
# Fedora which don't keep old packages around. If you don't like this checking
# interupting your command line usage, it's much better to have something
# manually check the metadata once an hour (yum-updatesd will do this).
# metadata_expire=90m

# PUT YOUR REPOS HERE OR IN separate files named file.repo
# in /etc/yum.repos.d
EOF
    return $contents;
}

done_testing();
