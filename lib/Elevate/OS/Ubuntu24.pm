package Elevate::OS::Ubuntu24;

=encoding utf-8

=head1 NAME

Elevate::OS::Ubuntu24 - Ubuntu24 custom values

=cut

use cPstrict;

use parent 'Elevate::OS::Ubuntu';

# The key represents the exact name of the file that is supported
# The value represents the contents that the file should contain after the
# upgrade has completed
#
# wp-toolkit-cpanel.list is left out until WP Toolkit publishes an
# Ubuntu-26.04 repository; supports_wp_toolkit is 0 until then, so the
# WPToolkit component blocks a server with WP Toolkit installed.
use constant vetted_apt_lists => {
    'alt-common-els-rollout.list' => q{deb [arch=amd64] https://rollout.alt.tuxcare.com/alt-common/slot-1/deb/ubuntu/26.04 resolute main
deb [arch=amd64] https://rollout.alt.tuxcare.com/alt-common/slot-2/deb/ubuntu/26.04 resolute main
deb [arch=amd64] https://rollout.alt.tuxcare.com/alt-common/slot-3/deb/ubuntu/26.04 resolute main
deb [arch=amd64] https://rollout.alt.tuxcare.com/alt-common/slot-4/deb/ubuntu/26.04 resolute main
deb [arch=amd64] https://rollout.alt.tuxcare.com/alt-common/slot-5/deb/ubuntu/26.04 resolute main
deb [arch=amd64] https://rollout.alt.tuxcare.com/alt-common/slot-6/deb/ubuntu/26.04 resolute main},

    'alt-common-els.list' => q{deb [arch=amd64] https://repo.alt.tuxcare.com/alt-common/deb/ubuntu/26.04/stable resolute main},

    'cpanel-plugins.list' => q{deb mirror://httpupdate.cpanel.net/cpanel-plugins-u26-mirrorlist ./},

    'droplet-agent.list' => q{deb [signed-by=/usr/share/keyrings/droplet-agent-keyring.gpg] https://repos-droplet.digitalocean.com/apt/droplet-agent main main},

    'EA4.list' => q{deb mirror://httpupdate.cpanel.net/ea4-u26-mirrorlist ./},

    'imunify-rollout.list' => q{deb [arch=amd64] https://download.imunify360.com/ubuntu/26.04/slot-1/ resolute main
deb [arch=amd64] https://download.imunify360.com/ubuntu/26.04/slot-2/ resolute main
deb [arch=amd64] https://download.imunify360.com/ubuntu/26.04/slot-3/ resolute main
deb [arch=amd64] https://download.imunify360.com/ubuntu/26.04/slot-4/ resolute main
deb [arch=amd64] https://download.imunify360.com/ubuntu/26.04/slot-5/ resolute main
deb [arch=amd64] https://download.imunify360.com/ubuntu/26.04/slot-6/ resolute main
deb [arch=amd64] https://download.imunify360.com/ubuntu/26.04/slot-7/ resolute main
deb [arch=amd64] https://download.imunify360.com/ubuntu/26.04/slot-8/ resolute main},

    'imunify360.list' => q{deb [arch=amd64] https://repo.imunify360.cloudlinux.com/imunify360/ubuntu/26.04/ resolute main},

    'mariadb.list' => q{deb [arch=amd64,arm64] https://archive.mariadb.org/mariadb-11.8/repo/ubuntu resolute main},

    'mysql.list' => q{# Use command 'dpkg-reconfigure mysql-apt-config' as root for modifications.
deb https://repo.mysql.com/apt/ubuntu/ resolute mysql-apt-config
deb https://repo.mysql.com/apt/ubuntu/ resolute mysql-8.4
deb https://repo.mysql.com/apt/ubuntu/ resolute mysql-tools
#deb https://repo.mysql.com/apt/ubuntu/ resolute mysql-tools-preview
deb-src https://repo.mysql.com/apt/ubuntu/ resolute mysql-8.4},

    map { my $thing = $_; "jetapps-$_.list" => "deb [signed-by=/usr/share/keyrings/jetapps-archive-keyring.gpg arch=amd64] https://repo.jetlicense.com/ubuntu resolute/$_ main" } qw{base plugins alpha beta edge rc release stable},
};

# Ubuntu 26.04 offers only MariaDB 11.8 and MySQL 8.4; older versions are
# upgraded before the distro upgrade starts.
use constant supported_cpanel_mysql_versions => qw{
  8.4
  11.8
};

use constant archive_dir                      => 'Ubuntu22-to-Ubuntu24';
use constant ea_alias                         => 'xUbuntu_26.04';
use constant expected_post_upgrade_major      => 26;
use constant is_experimental                  => 1;
use constant lts_supported                    => 140;
use constant minimum_supported_cpanel_version => 140;
use constant name                             => 'Ubuntu24';
use constant original_os_major                => 24;
use constant pretty_name                      => 'Ubuntu 24.04';
use constant should_archive_elevate_files     => 1;
use constant supports_wp_toolkit              => 0;
use constant upgrade_to_pretty_name           => 'Ubuntu 26.04';

1;
