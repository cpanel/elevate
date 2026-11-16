package Elevate::Components::WPToolkit;

=encoding utf-8

=head1 NAME

Elevate::Components::WPToolkit

=head2 check

Block the upgrade when WP Toolkit is installed and cannot be reinstalled on
the OS we are upgrading to. The check reads the installed package, so it holds
whether or not the WP Toolkit apt list is still enabled.

=head2 pre_distro_upgrade

Remove wp-toolkit

=head2 post_distro_upgrade

Reinstall wp-toolkit; when its installer cannot be fetched or fails, warn and
add a final notification instead of reporting a silent success

=cut

use cPstrict;

use Elevate::Constants ();
use Elevate::Fetch     ();
use Elevate::Notify    ();
use Elevate::OS        ();
use Elevate::PkgMgr    ();
use Elevate::StageFile ();

use Cpanel::Pkgr ();

use Cwd           ();
use File::Copy    ();
use Log::Log4perl qw(:easy);

use parent qw{Elevate::Components::Base};

sub check ($self) {

    $self->_blocker_wp_toolkit_not_supported();

    return;
}

sub _blocker_wp_toolkit_not_supported ($self) {
    return if Elevate::OS::supports_wp_toolkit();
    return unless Cpanel::Pkgr::is_installed('wp-toolkit-cpanel');

    my $target = Elevate::OS::upgrade_to_pretty_name();
    return $self->has_blocker(<<~"END");
    WP Toolkit is installed, and WP Toolkit does not yet publish packages for $target.
    ELevate would have to remove WP Toolkit and could not reinstall it.
    Wait for WP Toolkit to support $target, or remove WP Toolkit before upgrading.
    Disabling its apt list does not clear this blocker.
    END
}

sub pre_distro_upgrade ($self) {

    $self->run_once("_remove_wordpress_toolkit");

    return;
}

sub post_distro_upgrade ($self) {

    $self->run_once('_reinstall_wordpress_toolkit');

    return;
}

sub _remove_wordpress_toolkit ($self) {
    return unless Cpanel::Pkgr::is_installed('wp-toolkit-cpanel');

    INFO("Removing Wordpress Toolkit");

    INFO("Removing the rpm wp-toolkit-cpanel");
    backup_3rdparty_file('/usr/local/cpanel/3rdparty/wp-toolkit/var/wp-toolkit.sqlite3');
    backup_3rdparty_file('/usr/local/cpanel/3rdparty/wp-toolkit/var/etc/.shadow');

    Elevate::PkgMgr::remove('wp-toolkit-cpanel');

    Elevate::PkgMgr::remove_pkgs_from_repos(qw/wp-toolkit-cpanel wp-toolkit-thirdparties/);

    Elevate::StageFile::update_stage_file( { 'reinstall' => { 'wordpress_toolkit' => 1 } } );

    return;
}

sub _reinstall_wordpress_toolkit ($self) {
    return unless Elevate::StageFile::read_stage_file('reinstall')->{'wordpress_toolkit'};

    INFO("Restoring Wordpress Toolkit");
    my $installer_script = Elevate::Fetch::script( 'https://wp-toolkit.plesk.com/cPanel/installer.sh', 'wptk_installer' );

    my $status = -1;
    if ($installer_script) {
        $status = $self->ssystem( '/usr/bin/bash', $installer_script );
        unlink $installer_script;
    }

    return if $status == 0;

    # The upgrade itself is done, so carry on and restore cPanel's services;
    # the admin is told now and again in the final summary.
    Elevate::Notify::add_final_notification(
        <<~'EOS',
        elevate-cpanel removed WP Toolkit before the upgrade and could not reinstall it:
        its installer could not be fetched or failed (see the ELevate log).
        Reinstall it with: bash <(curl -sSL https://wp-toolkit.plesk.com/cPanel/installer.sh)
        EOS
        1
    );

    return;
}

sub backup_3rdparty_file ($file) {
    my $target = "$file.elevate_backup";
    return File::Copy::cp( $file, $target );
}

1;
