package Elevate::Components::ELS;

=encoding utf-8

=head1 NAME

Elevate::Components::ELS

=head2 check

noop

=head2 pre_distro_upgrade

Remove ELS repo files and ELS specific package

=head2 post_distro_upgrade

Point every TuxCare ELS repo at the upgraded distro's major version

=cut

use cPstrict;

use Elevate::Constants ();
use Elevate::OS        ();
use Elevate::PkgMgr    ();

use Cpanel::Pkgr  ();
use File::Slurper ();
use Log::Log4perl qw(:easy);

use parent qw{Elevate::Components::Base};

use constant ELS_PACKAGE => 'els-define';

sub pre_distro_upgrade ($self) {

    return unless Elevate::OS::remove_els();

    my @files_to_remove = qw{
      /etc/yum.repos.d/centos7-els.repo
      /etc/yum.repos.d/centos7-els-rollout.repo
    };

    foreach my $file (@files_to_remove) {
        if ( -e $file ) {
            unlink $file or WARN("Could not remove file $file: $!");
        }
    }

    Elevate::PkgMgr::remove(ELS_PACKAGE) if Cpanel::Pkgr::is_installed(ELS_PACKAGE);

    return;
}

# Deliberately not gated on remove_els(): that flag is about tearing down the
# CentOS 7 ELS repos and els-define, which is CentOS specific.  Every RPM distro
# we upgrade can be enrolled in TuxCare ELS, and the pinned baseurl breaks the
# package update the same way on each of them.
sub post_distro_upgrade ($self) {

    return unless Elevate::OS::update_tuxcare_els_repos();

    $self->_update_tuxcare_els_repos();

    return;
}

# TuxCare ships its ELS repo files (alt-common, alt-python, alt-nodejs,
# alt-ruby, php-els and their rollout slots) using $releasever, but each
# *-release package's postinstall script pins the baseurls to the original
# major version.  The distro upgrade keeps those edited config files, and the
# new *-release package finds no $releasever left to replace, so dnf keeps
# offering the old major's builds as updates for the new major's packages.
# Those builds need libraries the new major no longer has (libreadline.so.6 on
# el8, libnsl.so.2 on el9), which makes the stage 5 package update fail to
# resolve.  Repoint the baseurls at the major version we upgraded to.
#
# The files are found by the TuxCare host in their baseurls rather than by name
# so ELS products TuxCare adds later are covered too.  The host may follow a
# userinfo token, as php-els does ('https://$phpelstoken:@repo.alt...').
my $TUXCARE_BASEURL = qr{
    ^[ \t]*baseurl[ \t]*=[ \t]*
    https?://(?:[^/\s\@]*\@)?[^/\s\@:]*\.tuxcare\.com(?::[0-9]+)?(?=/)
}xmi;

sub _update_tuxcare_els_repos ($self) {

    my $from = Elevate::OS::original_os_major();
    my $to   = Elevate::OS::expected_post_upgrade_major();

    my $repo_dir = Elevate::Constants::YUM_REPOS_D;

    opendir( my $dh, $repo_dir ) or do {
        WARN("Could not read $repo_dir: $!");
        return;
    };
    my @files = sort map { "$repo_dir/$_" } grep { m{\.repo\z} } readdir $dh;
    closedir $dh;

    foreach my $file (@files) {
        next unless -f $file;

        my $contents = eval { File::Slurper::read_text($file) };
        if ( !defined $contents ) {
            WARN("Could not read $file: $@");
            next;
        }

        next unless $contents =~ $TUXCARE_BASEURL;

        my $updated = $contents;
        $updated =~ s{($TUXCARE_BASEURL\S*/el/)\Q$from\E(/)}{$1$to$2}g;

        if ( $updated eq $contents ) {
            DEBUG("No el$from baseurl found in $file; leaving it unchanged.");
            next;
        }

        eval { File::Slurper::write_text( $file, $updated ); 1 } or do {
            WARN("Could not update $file: $@");
            next;
        };

        INFO("Updated $file to use the el$to repos.");
    }

    return;
}

1;
