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

my $comet = cpev->new->get_component('Comet');

my $is_installed;
my $stage_file_data;
my %systemctl_status;
my @systemctl_calls;
my %systemctl_fail;
my @notifications;

my $mock_pkgr = Test::MockModule->new('Cpanel::Pkgr');
$mock_pkgr->redefine(
    is_installed                      => sub { return $is_installed; },
    list_files_from_installed_package => sub { return ( '/opt/Acme/branding.props', '/opt/Acme/backup-tool.x86_64' ) },
);

my $mock_upsf = Test::MockModule->new('Elevate::StageFile');
$mock_upsf->redefine(
    update_stage_file => sub { $stage_file_data = shift; },
    read_stage_file   => sub ($key) { return $stage_file_data->{$key} },
);

my $mock_notify = Test::MockModule->new('Elevate::Notify');
$mock_notify->redefine( add_final_notification => sub ( $msg, $warn_now = 0 ) { push @notifications, $msg; return } );

my $mock_comet = Test::MockModule->new('Elevate::Components::Comet');
$mock_comet->redefine(
    ssystem_hide_and_capture_output => sub ( $, @args ) {
        return { status => $systemctl_status{ $args[1] } // 0 };
    },
    ssystem => sub ( $, @args ) { push @systemctl_calls, [ @args[ 1 .. $#args ] ]; return $systemctl_fail{ $args[1] } // 0; },
);

{
    note "pre_distro_upgrade: not installed";

    $is_installed    = 0;
    $stage_file_data = {};

    $comet->pre_distro_upgrade();
    is( $stage_file_data, {}, 'did not touch the stage file' );
}

{
    note "pre_distro_upgrade: installed";

    $is_installed     = 1;
    %systemctl_status = ( 'is-enabled' => 0, 'is-active' => 3 );

    $comet->pre_distro_upgrade();
    is(
        $stage_file_data,
        { comet => { agent_installed => 1, agent_dir => '/opt/Acme', service_enabled => 1, service_active => 0 } },
        'recorded the service state'
    );
}

{
    note "post_distro_upgrade: never installed";

    $stage_file_data = {};
    @systemctl_calls = ();

    $comet->post_distro_upgrade();
    is( \@systemctl_calls, [], 'did nothing' );
}

{
    note "post_distro_upgrade: package survived";

    $is_installed = 1;

    $stage_file_data = { comet => { agent_installed => 1, agent_dir => '/tmp', service_enabled => 1, service_active => 1 } };
    @systemctl_calls = ();
    $comet->post_distro_upgrade();
    is(
        \@systemctl_calls,
        [ ['daemon-reload'], [ 'enable', 'backup-tool.service' ], [ 'start', 'backup-tool.service' ] ],
        'restored enabled and active state'
    );

    $stage_file_data = { comet => { agent_installed => 1, agent_dir => '/tmp', service_enabled => 0, service_active => 0 } };
    @systemctl_calls = ();
    $comet->post_distro_upgrade();
    is( \@systemctl_calls, [ ['daemon-reload'] ], 'did not enable or start a service that was off' );
}

{
    note "post_distro_upgrade: restore failures are reported";

    $is_installed    = 1;
    $stage_file_data = { comet => { agent_installed => 1, agent_dir => '/tmp', service_enabled => 1, service_active => 1 } };
    %systemctl_fail  = ( start => 1 );
    @notifications   = ();
    @systemctl_calls = ();
    $comet->post_distro_upgrade();
    is( \@notifications, ['Failed to start backup-tool.service'], 'reported the failed start' );

    %systemctl_fail = ( enable => 1, start => 1 );
    @notifications  = ();
    $comet->post_distro_upgrade();
    is( \@notifications, [ 'Failed to enable backup-tool.service', 'Failed to start backup-tool.service' ], 'reported both failures' );

    %systemctl_fail = ();
}

{
    note "post_distro_upgrade: package missing";

    $is_installed    = 1;
    $stage_file_data = { comet => { agent_installed => 1, agent_dir => '/nonexistent/Acme', service_enabled => 1, service_active => 0 } };

    my $reinstall_ok = 1;
    my $reinstalls   = 0;
    $mock_comet->redefine( _reinstall_agent => sub { $reinstalls++; return $reinstall_ok } );

    @systemctl_calls = ();
    $comet->post_distro_upgrade();
    is( $reinstalls,       1,                                                          'reinstalled the agent' );
    is( \@systemctl_calls, [ ['daemon-reload'], [ 'enable', 'backup-tool.service' ] ], 'then restored the service state' );
    message_seen( 'WARN', qr/missing after the OS upgrade/ );

    $reinstall_ok    = 0;
    @systemctl_calls = ();
    $comet->post_distro_upgrade();
    is( \@systemctl_calls, [], 'did not touch the service when the reinstall failed' );
    message_seen( 'WARN', qr/missing after the OS upgrade/ );
}

{
    note "_reinstall_agent";

    $mock_comet->unmock('_reinstall_agent');

    my $mock_lm = Test::MockModule->new('Cpanel::LoadModule');
    $mock_lm->redefine( load_perl_module => sub { die "no plugin\n" } );

    $is_installed = 0;
    is( Elevate::Components::Comet::_reinstall_agent($comet), 0, 'fails when the plugin cannot be loaded' );
    message_seen( 'ERROR', qr/Could not reinstall the Comet Backup agent: no plugin/ );

    my $initialized = 0;
    $mock_lm->redefine( load_perl_module => sub { return 1 } );
    no warnings 'once';
    local *Whostmgr::CometBackup::Setup::initialize = sub { $initialized++; $is_installed = 1; return };

    $is_installed = 0;
    is( Elevate::Components::Comet::_reinstall_agent($comet), 1, 'succeeds when the plugin installs the package' );
    is( $initialized,                                         1, 'ran the plugin initialize' );

    local *Whostmgr::CometBackup::Setup::initialize = sub { $initialized++; return };
    $is_installed = 0;
    is( Elevate::Components::Comet::_reinstall_agent($comet), 0, 'fails when the package is still missing' );
    message_seen( 'ERROR', qr/Could not reinstall the Comet Backup agent: the package is still missing/ );
}

no_messages_seen();
done_testing();
