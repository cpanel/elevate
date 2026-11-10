#!/usr/local/cpanel/3rdparty/bin/perl

#                                      Copyright 2024 WebPros International, LLC
#                                                           All rights reserved.
# copyright@cpanel.net                                         http://cpanel.net
# This code is subject to the cPanel license. Unauthorized copying is prohibited.

use FindBin;

use Test2::V0;
use Test2::Tools::Explain;
use Test2::Plugin::NoWarnings;
use Test2::Tools::Exception;

use Test::MockFile 0.032 qw<nostrict>;
use Test::MockModule qw/strict/;

use lib $FindBin::Bin . "/lib";
use Test::Elevate;

use cPstrict;

use Elevate::Usage;

require $FindBin::Bin . '/../elevate-cpanel';

{
    set_os_to_centos_7();

    my $obj = Elevate::PkgMgr::instance();
    isa_ok $obj, 'Elevate::PkgMgr::YUM';

    $Elevate::PkgMgr::PKGUTILITY = undef;
}

{
    set_os_to_cloudlinux_7();

    my $obj = Elevate::PkgMgr::instance();
    isa_ok $obj, 'Elevate::PkgMgr::YUM';

    $Elevate::PkgMgr::PKGUTILITY = undef;
}

{
    set_os_to_ubuntu_20();

    my $obj = Elevate::PkgMgr::instance();
    isa_ok $obj, 'Elevate::PkgMgr::APT';

    $Elevate::PkgMgr::PKGUTILITY = undef;
}

{
    set_os_to_almalinux_8();

    my $obj = Elevate::PkgMgr::instance();
    isa_ok $obj, 'Elevate::PkgMgr::YUM';

    $Elevate::PkgMgr::PKGUTILITY = undef;
}

{
    note 'Test PkgMgr methods';

    my @skip = qw{ factory instance BEGIN PKGUTILITY };

    my @stash = sort keys %{Elevate::PkgMgr::};

    my $package = q[Elevate::PkgMgr];

    foreach my $sub (@stash) {
        next if $sub =~ m{::};
        next if grep { $_ eq $sub } @skip;

        ok( Elevate::PkgMgr::YUM->can($sub), "Elevate::PkgMgr::YUM::$sub" );
        ok( Elevate::PkgMgr::APT->can($sub), "Elevate::PkgMgr::APT::$sub" );
    }
}

{
    note 'Test PkgMgr::APT::makecache filtering';

    set_os_to_ubuntu_20();

    my $mock_pkgmgr = Test::MockModule->new('Elevate::Roles::Run');
    $mock_pkgmgr->redefine(
        ssystem_capture_output => {
            stderr => [
                'something',
                'WARNING: apt does not have a stable CLI interface. Use with caution in scripts.',
                'W: https://wp-toolkit.plesk.com/cPanel/Ubuntu-20.04-x86_64/6.6.4/wp-toolkit/./InRelease: Key is stored in legacy trusted.gpg keyring (/etc/apt/trusted.gpg), see the DEPRECATION section in apt-key(8) for details.',
                'W: https://wp-toolkit.plesk.com/cPanel/Ubuntu-24.04-x86_64/latest/wp-toolkit/./InRelease: Signature by key F32E57CE8F22D26D0864E3C1BA338AA6D9170F80 uses weak algorithm (rsa1024)',
                'something else',
                'E: The repository https://example.invalid noble Release is not signed.',
            ],
        }
    );

    my $obj = Elevate::PkgMgr::instance();
    is(
        $obj->makecache(),
        "something\nsomething else\nE: The repository https://example.invalid noble Release is not signed.",
        "makecache() filters the warnings that leave apt usable, and keeps the errors"
    );
}

{
    note 'Test PkgMgr::APT::remove_cpanel_exclude_packages_file (RE-1668)';

    set_os_to_ubuntu_20();
    my $obj = Elevate::PkgMgr::instance();

    my $exclude_file = '/etc/apt/preferences.d/99-cpanel-exclude-packages';

    my $mock_exclude = Test::MockFile->file( $exclude_file, "Package: base-files\nPin: release *\nPin-Priority: -1\n" );
    ok( -e $exclude_file, 'exclude file exists before removal' );
    $obj->remove_cpanel_exclude_packages_file();
    ok( !-e $exclude_file, 'exclude file removed when present' );

    # File is now absent; a second call should be a harmless noop.
    ok( lives { $obj->remove_cpanel_exclude_packages_file() }, 'removal is a noop when the file is absent' );
    ok( !-e $exclude_file,                                     'exclude file remains absent' );
}

{
    note 'Test PkgMgr::APT::get_installed_pkgs_in_repo finds the jetapps lists of any release';

    my $mock_run = Test::MockModule->new('Elevate::Roles::Run');
    $mock_run->redefine( ssystem_and_die => 1 );

    my $mock_pkgr = Test::MockModule->new('Cpanel::Pkgr');
    $mock_pkgr->redefine( is_installed => sub ($pkg) { return $pkg ne 'jetbackup-not-installed' } );

    my $lists_dir = '/var/lib/apt/lists';

    # Each source release reads the jetapps lists of its own codename.
    foreach my $case ( [ 22 => 'jammy' ], [ 24 => 'noble' ] ) {
        my ( $major, $codename ) = @$case;

        Test::Elevate::set_os_to( 'ubuntu', $major );
        $Elevate::PkgMgr::PKGUTILITY = undef;
        my $obj = Elevate::PkgMgr::instance();

        # The lookalike host would match if the dots in the pattern were not
        # escaped, and there is no beta list, so jetapps-beta finds nothing.
        my %lists = (
            "repo.jetlicense.com_ubuntu_dists_${codename}_stable_main_binary-amd64_Packages" => "Package: jetbackup5-cpanel\nVersion: 5\n\nPackage: jetbackup-not-installed\nVersion: 1\n",
            "repo.jetlicense.com_ubuntu_dists_${codename}_base_main_binary-amd64_Packages"   => "Package: jetphp81\nVersion: 8\n",
            "repoXjetlicenseXcom_ubuntu_dists_${codename}_beta_main_binary-amd64_Packages"   => "Package: lookalike-pkg\nVersion: 1\n",
            "archive.ubuntu.com_ubuntu_dists_${codename}_main_binary-amd64_Packages"         => "Package: bash\nVersion: 5\n",
        );
        my @mock_lists = map { Test::MockFile->file( "$lists_dir/$_", $lists{$_} ) } sort keys %lists;
        my $mock_dir   = Test::MockFile->dir($lists_dir);

        is(
            [ $obj->get_installed_pkgs_in_repo(qw/jetapps jetapps-stable jetapps-beta/) ],
            [qw/jetphp81 jetbackup5-cpanel/],
            "Ubuntu $major: installed packages from the $codename jetapps lists are found, and only those"
        );

        is(
            [ $obj->get_installed_pkgs_in_repo(qw/jetapps-beta/) ],
            [],
            "Ubuntu $major: jetapps-beta matches no list of another tier or host"
        );
    }

    $Elevate::PkgMgr::PKGUTILITY = undef;
}

done_testing();
exit;
