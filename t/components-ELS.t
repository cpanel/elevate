#!/usr/local/cpanel/3rdparty/bin/perl

#                                      Copyright 2024 WebPros International, LLC
#                                                           All rights reserved.
# copyright@cpanel.net                                         http://cpanel.net
# This code is subject to the cPanel license. Unauthorized copying is prohibited.

package test::cpev::components;

use FindBin;

use Test2::V0;
use Test2::Tools::Explain;
use Test2::Plugin::NoWarnings;
use Test2::Tools::Exception;
use Test2::Tools::Mock;

use Test::MockModule qw/strict/;
use Test::MockFile 0.032;

use lib $FindBin::Bin . "/lib";
use Test::Elevate;

use cPstrict;

my $mock_stage_file = Test::MockFile->file( '/var/cpanel/elevate', '' );

my $REPOS_D = '/etc/yum.repos.d';

my $ALT_COMMON         = "$REPOS_D/alt-common-els.repo";
my $ALT_COMMON_ROLLOUT = "$REPOS_D/alt-common-els-rollout.repo";

# Every file the TuxCare ELS *-release packages install
my @ELS_FILES = map { "$REPOS_D/$_" } qw{
  alt-common-els.repo     alt-common-els-rollout.repo
  alt-nodejs-els.repo     alt-nodejs-els-rollout.repo
  alt-python-els.repo     alt-python-els-rollout.repo
  alt-ruby-els.repo       alt-ruby-els-rollout.repo
  php-els.repo            php-els-rollout.repo
};

my $mock_repos_d = Test::MockFile->dir($REPOS_D);

my $comp = cpev->new->get_component('ELS');

# What the ELS tooling leaves behind on a CentOS 7 system: the baseurls are
# pinned to el/7 rather than using $releasever.
my $pinned_el7 = <<~'EOS';
[alt-common]
name = alt common Extended Lifecycle Support by TuxCare
baseurl = https://repo.alt.tuxcare.com/alt-common/rpm/el/7/stable/$basearch/
enabled=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-TuxCare
gpgcheck=1
EOS

my $expected_el8 = $pinned_el7;
$expected_el8 =~ s{/el/7/}{/el/8/};

my $pinned_rollout_el7 = <<~'EOS';
[alt-common-rollout-1]
name = alt common ELS by TuxCare - Gradual Rollout Slot 1
baseurl = https://rollout.alt.tuxcare.com/alt-common/slot-1/rpm/el/7/$basearch/
enabled=1
skip_if_unavailable=True

[alt-common-rollout-1-bypass]
name = alt common ELS by TuxCare - Gradual Rollout Slot 1 Bypass
baseurl = https://rollout.alt.tuxcare.com/alt-common/slot-1-bypass/rpm/el/7/$basearch/
enabled=0
skip_if_unavailable=True
EOS

my $expected_rollout_el8 = $pinned_rollout_el7;
$expected_rollout_el8 =~ s{/el/7/}{/el/8/}g;

# The baseurl shapes of every TuxCare ELS repo file, captured from a
# CloudLinux 8 server.  The main repos carry the ELS token in the path, or for
# php-els as userinfo in front of the host.
sub els_repo_contents ($major) {
    my %contents;
    foreach my $product (qw{nodejs python ruby}) {
        $contents{"$REPOS_D/alt-$product-els.repo"} = <<~"EOS";
        [alt-$product]
        baseurl = https://repo.alt.tuxcare.com/alt-$product-els/\$alt${product}elstoken/rpm/el/$major/stable/\$basearch/
        enabled=0
        EOS
        $contents{"$REPOS_D/alt-$product-els-rollout.repo"} = <<~"EOS";
        [alt-$product-els-rollout-1]
        baseurl = https://rollout.alt.tuxcare.com/alt-$product-els/slot-1/rpm/el/$major/\$basearch/
        enabled=1

        [alt-$product-els-rollout-1-bypass]
        baseurl = https://rollout.alt.tuxcare.com/alt-$product-els/slot-1-bypass/rpm/el/$major/\$basearch/
        enabled=0
        EOS
    }
    $contents{"$REPOS_D/php-els.repo"} = <<~"EOS";
    [php-els]
    baseurl = https://\$phpelstoken:\@repo.alt.tuxcare.com/alt-php-els/rpm/el/$major/stable/\$basearch/
    enabled=0
    EOS
    $contents{"$REPOS_D/php-els-rollout.repo"} = <<~"EOS";
    [alt-php-els-rollout-1]
    baseurl = https://rollout.alt.tuxcare.com/alt-php-els/slot-1/rpm/el/$major/\$basearch/
    enabled=1
    EOS
    $contents{$ALT_COMMON}         = $pinned_el7         =~ s{/el/7/}{/el/$major/}gr;
    $contents{$ALT_COMMON_ROLLOUT} = $pinned_rollout_el7 =~ s{/el/7/}{/el/$major/}gr;
    return \%contents;
}

foreach my $upgrade ( [ 'cent', 7, 8 ], [ 'cloud', 7, 8 ], [ 'alma', 8, 9 ], [ 'cloud', 8, 9 ] ) {
    my ( $distro, $from, $to ) = @$upgrade;

    note "post_distro_upgrade repoints every TuxCare ELS repo on $distro $from";

    set_os_to( $distro, $from );

    my $pinned   = els_repo_contents($from);
    my $expected = els_repo_contents($to);

    my @mocks = map { Test::MockFile->file( $_, $pinned->{$_} ) } @ELS_FILES;

    is( $comp->post_distro_upgrade(), undef, 'post_distro_upgrade succeeds' );

    is( $_->contents(), $expected->{ $_->path() }, $_->path() . " now points at el$to" ) foreach @mocks;

    message_seen( 'INFO', "Updated $_ to use the el$to repos." ) foreach sort @ELS_FILES;
    no_messages_seen();
}

{
    note 'post_distro_upgrade is a noop on Ubuntu, which repoints via vetted_apt_lists';

    set_os_to( 'ubuntu', 20 );

    my $mock_alt     = Test::MockFile->file( $ALT_COMMON,         $pinned_el7 );
    my $mock_rollout = Test::MockFile->file( $ALT_COMMON_ROLLOUT, $pinned_rollout_el7 );

    is( $comp->post_distro_upgrade(), undef,               'returns early' );
    is( $mock_alt->contents(),        $pinned_el7,         'alt-common repo file is left untouched' );
    is( $mock_rollout->contents(),    $pinned_rollout_el7, 'alt-common rollout repo file is left untouched' );

    no_messages_seen();
}

{
    note 'post_distro_upgrade is idempotent and skips missing files';

    set_os_to( 'cent', 7 );

    my $mock_alt     = Test::MockFile->file( $ALT_COMMON, $expected_el8 );
    my $mock_rollout = Test::MockFile->file($ALT_COMMON_ROLLOUT);            # does not exist

    is( $comp->post_distro_upgrade(), undef, 'post_distro_upgrade succeeds' );

    is( $mock_alt->contents(), $expected_el8, 'already updated file is left alone' );
    ok( !-e $ALT_COMMON_ROLLOUT, 'missing file is not created' );

    message_seen( 'DEBUG', "No el7 baseurl found in $ALT_COMMON; leaving it unchanged." );

    no_messages_seen();
}

{
    note 'unrelated baseurls are not rewritten';

    set_os_to( 'cent', 7 );

    my $unrelated = <<~'EOS';
    [alt-common]
    baseurl = https://repo.alt.tuxcare.com/alt-common/rpm/el7/stable/$basearch/
    #baseurl = https://repo.alt.tuxcare.com/alt-common/rpm/el/7/stable/$basearch/
    enabled=1
    EOS

    my $mock_alt = Test::MockFile->file( $ALT_COMMON, $unrelated );

    is( $comp->post_distro_upgrade(), undef,      'post_distro_upgrade succeeds' );
    is( $mock_alt->contents(),        $unrelated, 'nothing rewritten when no /el/7/ baseurl is present' );

    message_seen( 'DEBUG', "No el7 baseurl found in $ALT_COMMON; leaving it unchanged." );
    no_messages_seen();
}

{
    note 'repos that are not served by TuxCare are left alone';

    set_os_to( 'cloud', 8 );

    my %others = (
        "$REPOS_D/third-party.repo" => <<~'EOS',
        [third-party]
        baseurl = https://mirror.example.com/rpm/el/8/$basearch/
        enabled=1
        EOS
        "$REPOS_D/lookalike.repo" => <<~'EOS',
        [lookalike]
        baseurl = https://repo.tuxcare.com.example.com/alt-python-els/rpm/el/8/$basearch/
        enabled=1
        EOS
        "$REPOS_D/mentions-tuxcare.repo" => <<~'EOS',
        [mentions-tuxcare]
        name = see https://repo.alt.tuxcare.com/alt-python-els/rpm/el/8/
        baseurl = https://mirror.example.com/tuxcare.com/rpm/el/8/$basearch/
        enabled=1
        EOS
        "$REPOS_D/alt-python-els.repo.rpmnew" => <<~'EOS',
        [alt-python]
        baseurl = https://repo.alt.tuxcare.com/alt-python-els/rpm/el/8/stable/$basearch/
        EOS
    );

    my @mocks = map { Test::MockFile->file( $_, $others{$_} ) } sort keys %others;

    is( $comp->post_distro_upgrade(), undef, 'post_distro_upgrade succeeds' );

    is( $_->contents(), $others{ $_->path() }, $_->path() . ' is left untouched' ) foreach @mocks;

    no_messages_seen();
}

{
    note 'a failed write warns and does not claim success';

    set_os_to( 'cent', 7 );

    my $mock_alt = Test::MockFile->file( $ALT_COMMON, $pinned_el7 );

    my $mock_slurper = Test::MockModule->new('File::Slurper');
    $mock_slurper->redefine( write_text => sub { die "disk is full\n" } );

    is( $comp->post_distro_upgrade(), undef, 'post_distro_upgrade survives a failed write' );

    like( $mock_alt->contents(), qr{/el/7/}, 'file is left at its original content' );

    message_seen( 'WARN', qr{Could not update \Q$ALT_COMMON\E: disk is full} );
    no_messages_seen();
}

{
    note 'an unreadable file warns and moves on';

    set_os_to( 'cent', 7 );

    my $mock_alt = Test::MockFile->file( $ALT_COMMON, $pinned_el7 );

    my $mock_slurper = Test::MockModule->new('File::Slurper');
    $mock_slurper->redefine( read_text => sub { die "permission denied\n" } );

    is( $comp->post_distro_upgrade(), undef, 'post_distro_upgrade survives an unreadable file' );

    message_seen( 'WARN', qr{Could not read \Q$ALT_COMMON\E: permission denied} );
    no_messages_seen();
}

{
    note 'pre_distro_upgrade removes the centos7 ELS repos';

    set_os_to( 'cent', 7 );

    my $mock_els         = Test::MockFile->file( '/etc/yum.repos.d/centos7-els.repo',         'els' );
    my $mock_els_rollout = Test::MockFile->file( '/etc/yum.repos.d/centos7-els-rollout.repo', 'rollout' );

    my $mock_pkgr = Test::MockModule->new('Cpanel::Pkgr');
    $mock_pkgr->redefine( is_installed => sub { return 0 } );

    is( $comp->pre_distro_upgrade(), undef, 'pre_distro_upgrade succeeds' );

    ok( !-e '/etc/yum.repos.d/centos7-els.repo',         'centos7-els.repo is removed' );
    ok( !-e '/etc/yum.repos.d/centos7-els-rollout.repo', 'centos7-els-rollout.repo is removed' );

    no_messages_seen();
}

{
    note 'pre_distro_upgrade is a noop when the OS does not use ELS';

    set_os_to( 'cloud', 7 );

    my $mock_els = Test::MockFile->file( '/etc/yum.repos.d/centos7-els.repo', 'els' );

    is( $comp->pre_distro_upgrade(), undef, 'returns early' );
    ok( -e '/etc/yum.repos.d/centos7-els.repo', 'centos7-els.repo is left in place' );

    no_messages_seen();
}

done_testing();
