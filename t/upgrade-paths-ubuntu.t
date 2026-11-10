#!/usr/local/cpanel/3rdparty/bin/perl

#                                      Copyright 2026 WebPros International, LLC
#                                                           All rights reserved.
# copyright@cpanel.net                                         http://cpanel.net
# This code is subject to the cPanel license. Unauthorized copying is prohibited.

use cPstrict;

use FindBin;

use Test2::V0;
use Test2::Plugin::NoWarnings;

use lib $FindBin::Bin . "/../lib";
use Elevate::OS ();

use lib $FindBin::Bin . "/lib";
use Test::Elevate::OS ();

# Ubuntu servers move one LTS release at a time: each supported source
# release upgrades to the next LTS, never further.
my %expected = (
    20 => { to => 22, pretty => 'Ubuntu 22.04' },
    22 => { to => 24, pretty => 'Ubuntu 24.04' },
    24 => { to => 26, pretty => 'Ubuntu 26.04' },
);

my @ubuntu = map { ( split ' ' )[1] } grep { m/^Ubuntu / } Elevate::OS::SUPPORTED_DISTROS();
is( [ sort { $a <=> $b } @ubuntu ], [ sort { $a <=> $b } keys %expected ], 'every supported Ubuntu release has an expected upgrade target' );

foreach my $major (@ubuntu) {
    Test::Elevate::OS::set_os_to( 'ubuntu', $major );

    is( Elevate::OS::original_os_major(),           $major,                      "Ubuntu $major upgrades from $major" );
    is( Elevate::OS::expected_post_upgrade_major(), $expected{$major}->{to},     "Ubuntu $major upgrades one LTS release, to $expected{$major}->{to}" );
    is( Elevate::OS::upgrade_to_pretty_name(),      $expected{$major}->{pretty}, "Ubuntu $major names its target $expected{$major}->{pretty}" );
}

done_testing();
