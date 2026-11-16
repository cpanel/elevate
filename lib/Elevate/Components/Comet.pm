package Elevate::Components::Comet;

=encoding utf-8

=head1 NAME

Elevate::Components::Comet

=head2 check

noop

=head2 pre_distro_upgrade

If the Comet Backup agent (backup-tool) is installed, record whether its
service is enabled and active in the stage file.

The package has no repository, so unlike Acronis and R1Soft it cannot be
removed and reinstalled.  It is left in place.

=head2 post_distro_upgrade

If the agent had been installed:
    Verify the package and its /opt/<BRAND> directory survived the upgrade.
    If they did not, reinstall the agent with the cPanel Comet Backup plugin.
    Restore the service's enabled and active state.

=cut

use cPstrict;

use Elevate::Constants ();
use Elevate::Notify    ();
use Elevate::StageFile ();

use Cpanel::LoadModule ();
use Cpanel::Pkgr       ();

use Log::Log4perl qw(:easy);

use parent qw{Elevate::Components::Base};

use constant SYSTEMCTL => '/usr/bin/systemctl';

sub pre_distro_upgrade ($self) {

    return unless Cpanel::Pkgr::is_installed(Elevate::Constants::COMET_BACKUP_PACKAGE);

    my $unit = Elevate::Constants::COMET_BACKUP_SERVICE;

    Elevate::StageFile::update_stage_file(
        {
            comet => {
                agent_installed => 1,
                agent_dir       => $self->_agent_dir,
                service_enabled => $self->_systemctl_ok( 'is-enabled', $unit ),
                service_active  => $self->_systemctl_ok( 'is-active',  $unit ),
            }
        }
    );

    return;
}

sub post_distro_upgrade ($self) {

    my $comet_info = Elevate::StageFile::read_stage_file('comet');

    return unless $comet_info->{agent_installed};

    my $dir = $comet_info->{agent_dir};

    if ( !Cpanel::Pkgr::is_installed(Elevate::Constants::COMET_BACKUP_PACKAGE) || !length $dir || !-d $dir ) {
        WARN('The Comet Backup agent is missing after the OS upgrade. Reinstalling it with the cPanel Comet Backup plugin.');
        return unless $self->_reinstall_agent;
    }

    my $unit = Elevate::Constants::COMET_BACKUP_SERVICE;

    $self->ssystem( SYSTEMCTL, 'daemon-reload' );

    foreach my $action ( $comet_info->{service_enabled} ? 'enable' : (), $comet_info->{service_active} ? 'start' : () ) {
        next if !$self->ssystem( SYSTEMCTL, $action, $unit );
        Elevate::Notify::add_final_notification( "Failed to $action $unit", 1 );
    }

    return;
}

sub _reinstall_agent ($self) {

    # Optional: the plugin RPM may not be installed.
    # It is installed by cPanelPlugins, which runs before this component in post_distro_upgrade.
    my $ok = eval {
        Cpanel::LoadModule::load_perl_module('Whostmgr::CometBackup::Setup');
        Whostmgr::CometBackup::Setup::initialize();
        1;
    };

    return 1 if $ok && Cpanel::Pkgr::is_installed(Elevate::Constants::COMET_BACKUP_PACKAGE);

    ERROR( "Could not reinstall the Comet Backup agent: " . ( $@ || 'the package is still missing' ) . " Reinstall it from the Comet Backup page in WHM." );

    return 0;
}

# The install directory is branded (/opt/<BRAND>), so ask the package for it
sub _agent_dir ($self) {
    my ($bin) = grep { m{\A/opt/[^/]+/backup-tool} } Cpanel::Pkgr::list_files_from_installed_package( Elevate::Constants::COMET_BACKUP_PACKAGE() );
    return $bin ? ( $bin =~ s{/[^/]+\z}{}r ) : '';
}

sub _systemctl_ok ( $self, @args ) {
    return $self->ssystem_hide_and_capture_output( SYSTEMCTL, @args )->{status} == 0 ? 1 : 0;
}

1;
