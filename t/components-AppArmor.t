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

use Test::MockFile 0.032;
use Test::MockModule qw/strict/;

use lib $FindBin::Bin . "/lib";
use Test::Elevate;

use cPstrict;

my $apparmor = cpev->get_component('AppArmor');

my @mkdir_calls;
my $mkdir_result = 1;
my $mock_safedir = Test::MockModule->new('Cpanel::SafeDir::MK');
$mock_safedir->redefine(
    safemkdir => sub (@args) {
        push @mkdir_calls, \@args;
        return $mkdir_result;
    },
);

{
    note 'no /etc/apparmor.d: nothing to restore';

    my $mock_apparmor_dir = Test::MockFile->dir('/etc/apparmor.d');
    my $mock_disable_dir  = Test::MockFile->dir('/etc/apparmor.d/disable');

    @mkdir_calls = ();
    is( $apparmor->post_distro_upgrade, undef, 'Returns when /etc/apparmor.d is missing' );
    is( \@mkdir_calls,                  [],    'Creates nothing' );
}

{
    note '/etc/apparmor.d/disable present: left as it is';

    my $mock_apparmor_dir = Test::MockFile->new_dir('/etc/apparmor.d');
    my $mock_disable_dir  = Test::MockFile->new_dir('/etc/apparmor.d/disable');

    @mkdir_calls = ();
    is( $apparmor->post_distro_upgrade, undef, 'Returns when the directory exists' );
    is( \@mkdir_calls,                  [],    'Creates nothing' );
}

{
    note '/etc/apparmor.d/disable removed by the distro upgrade';

    my $mock_apparmor_dir = Test::MockFile->new_dir('/etc/apparmor.d');
    my $mock_disable_dir  = Test::MockFile->dir('/etc/apparmor.d/disable');

    @mkdir_calls = ();
    is( $apparmor->post_distro_upgrade, undef,                                   'Recreates the directory' );
    is( \@mkdir_calls,                  [ [ '/etc/apparmor.d/disable', 0755 ] ], 'Creates /etc/apparmor.d/disable with mode 0755' );
    message_seen( INFO => 'Recreating /etc/apparmor.d/disable, which the distro upgrade removed' );

    $mkdir_result = 0;
    like( dies { $apparmor->post_distro_upgrade }, qr{^Unable to create /etc/apparmor\.d/disable}, 'Dies when the directory cannot be created, so --continue retries it' );
    message_seen( INFO => 'Recreating /etc/apparmor.d/disable, which the distro upgrade removed' );
    $mkdir_result = 1;
}

no_messages_seen();

done_testing();
