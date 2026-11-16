#!/usr/local/cpanel/3rdparty/bin/perl

#                                      Copyright 2026 WebPros International, LLC
#                                                           All rights reserved.
# copyright@cpanel.net                                         http://cpanel.net
# This code is subject to the cPanel license. Unauthorized copying is prohibited.

package test::cpev::components;

use FindBin;

use Test2::V0;
use Test2::Tools::Explain;
use Test2::Plugin::NoWarnings;
use Test2::Tools::Exception;

use Test::MockModule qw/strict/;

use lib $FindBin::Bin . "/lib";
use Test::Elevate;

use cPstrict;

my $mock_pkgr = Test::MockModule->new('Cpanel::Pkgr');

my $cpev = cpev->new;
my $wptk = $cpev->get_blocker('WPToolkit');

{
    note 'Ubuntu 24: WP Toolkit installed blocks the upgrade';

    set_os_to( 'ubuntu', 24 );

    # The check reads the package, so it fires whether or not
    # wp-toolkit-cpanel.list is still enabled.
    $mock_pkgr->redefine( is_installed => sub ($pkg) { return $pkg eq 'wp-toolkit-cpanel' } );

    is(
        $wptk->_blocker_wp_toolkit_not_supported(),
        {
            id  => q[Elevate::Components::WPToolkit::_blocker_wp_toolkit_not_supported],
            msg => <<~'EOS',
            WP Toolkit is installed, and WP Toolkit does not yet publish packages for Ubuntu 26.04.
            ELevate would have to remove WP Toolkit and could not reinstall it.
            Wait for WP Toolkit to support Ubuntu 26.04, or remove WP Toolkit before upgrading.
            Disabling its apt list does not clear this blocker.
            EOS
        },
        'blocks while wp-toolkit-cpanel is installed'
    );

    $mock_pkgr->redefine( is_installed => 0 );
    is( $wptk->_blocker_wp_toolkit_not_supported(), undef, 'no blocker once WP Toolkit is removed' );
}

{
    note 'Targets with WP Toolkit packages never block';

    $mock_pkgr->redefine( is_installed => 1 );

    foreach my $case ( [ ubuntu => 20 ], [ ubuntu => 22 ], [ alma => 8 ], [ alma => 9 ], [ cent => 7 ], [ cloud => 8 ] ) {
        my ( $distro, $major ) = @$case;
        set_os_to( $distro, $major );
        is( $wptk->_blocker_wp_toolkit_not_supported(), undef, "no blocker on $distro $major with WP Toolkit installed" );
    }
}

{
    note '_reinstall_wordpress_toolkit reports a failed reinstall';

    set_os_to( 'ubuntu', 22 );

    my $mock_stagefile = Test::MockModule->new('Elevate::StageFile');
    my $reinstall      = {};
    $mock_stagefile->redefine( read_stage_file => sub ( $key, @ ) { return $reinstall } );

    my $mock_fetch  = Test::MockModule->new('Elevate::Fetch');
    my $mock_base   = Test::MockModule->new('Elevate::Components::Base');
    my $mock_notify = Test::MockModule->new('Elevate::Notify');

    my @notifications;
    $mock_notify->redefine( add_final_notification => sub ( $msg, $warn_now = 0 ) { push @notifications, [ $msg, $warn_now ]; return 1 } );

    my @ran;
    my $status = 0;
    $mock_base->redefine( ssystem => sub ( $self, @args ) { push @ran, [@args]; return $status } );
    $mock_fetch->redefine( script => '/tmp/wptk_installer_test.sh' );

    ok( lives { $wptk->_reinstall_wordpress_toolkit() }, 'nothing to restore' );
    is( \@ran,           [], 'installer is not run when WP Toolkit was not removed' );
    is( \@notifications, [], 'no notification when WP Toolkit was not removed' );

    $reinstall = { wordpress_toolkit => 1 };

    ok( lives { $wptk->_reinstall_wordpress_toolkit() }, 'installer succeeds' );
    is( \@ran,           [ [ '/usr/bin/bash', '/tmp/wptk_installer_test.sh' ] ], 'installer runs with bash' );
    is( \@notifications, [],                                                     'no notification on success' );

    @ran    = ();
    $status = 256;
    ok( lives { $wptk->_reinstall_wordpress_toolkit() }, 'installer fails, the stage carries on' );
    is( scalar @notifications, 1, 'a failed installer adds one final notification' );
    is( $notifications[0][1],  1, 'and warns now' );
    like( $notifications[0][0], qr/could not reinstall it/, 'the notification says WP Toolkit is missing' );

    @ran           = ();
    @notifications = ();
    $mock_fetch->redefine( script => undef );
    ok( lives { $wptk->_reinstall_wordpress_toolkit() }, 'installer cannot be fetched' );
    is( \@ran,                 [], 'nothing is run without an installer' );
    is( scalar @notifications, 1,  'a missing installer adds one final notification' );
}

done_testing();
exit;
