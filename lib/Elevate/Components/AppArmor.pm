package Elevate::Components::AppArmor;

=encoding utf-8

=head1 NAME

Elevate::Components::AppArmor

=head2 check

noop

=head2 pre_distro_upgrade

noop

=head2 post_distro_upgrade

Recreate /etc/apparmor.d/disable when the distro upgrade removed it.

do-release-upgrade purges packages the new release no longer carries. A
package built with dh_apparmor (passt, pulled in with podman, is one) runs
'rmdir /etc/apparmor.d/disable' when it is purged, so an empty directory is
gone even though the apparmor package still ships it. cPanel disables the
distro's proftpd profile with a link in that directory; without it the
profile stays loaded and proftpd is denied /etc/proftpd.conf.

=cut

use cPstrict;

use Cpanel::SafeDir::MK ();

use Log::Log4perl qw(:easy);

use parent qw{Elevate::Components::Base};

use constant APPARMOR_DIR => '/etc/apparmor.d';
use constant DISABLE_DIR  => APPARMOR_DIR . '/disable';

sub post_distro_upgrade ($self) {
    return unless -d APPARMOR_DIR;
    return if -d DISABLE_DIR;

    INFO( 'Recreating ' . DISABLE_DIR . ', which the distro upgrade removed' );
    Cpanel::SafeDir::MK::safemkdir( DISABLE_DIR, 0755 ) or die 'Unable to create ' . DISABLE_DIR . ": $!\n";

    return;
}

1;
