package Elevate::OS::CloudLinux;

=encoding utf-8

=head1 NAME

Elevate::OS::CloudLinux - CloudLinux base class

=cut

use cPstrict;

use parent 'Elevate::OS::RHEL';

use constant default_upgrade_to              => 'CloudLinux';
use constant leapp_repo_prod                 => 'cloudlinux-elevate';
use constant leapp_repo_beta                 => 'cloudlinux-elevate-updates-testing';
use constant leapp_can_handle_imunify        => 1;
use constant leapp_can_handle_kernelcare     => 1;
use constant leapp_data_pkg                  => 'leapp-data-cloudlinux';
use constant leapp_flag                      => '--nowarn';
use constant name                            => 'CloudLinux';
use constant pretty_name                     => 'CloudLinux';
use constant provides_mysql_governor         => 1;
use constant should_check_cloudlinux_license => 1;

sub vetted_yum_repo ($self) {
    my @vetted_cloudlinux_yum_repo = (
        qr/^cloudlinux(?:-(?:base|updates(?:-testing)?|extras|compat|imunify360|elevate))?$/,

        # The primary repo on every commercial CloudLinux install: the stock
        # cloudlinux.repo that cloudlinux-release owns ships
        # [cloudlinux-$basearch-server-$releasever] as its only enabled stanza,
        # on both CloudLinux 7 and 8.  _check_yum_repos() matches the raw
        # section header, so the unexpanded form has to be vetted alongside the
        # expanded one that clmirror.repo and the CLN tooling write out.  The
        # stock file spells the -source and -debuginfo siblings out in full, so
        # only the expanded form takes those suffixes.  Keep the arch spelled
        # out rather than a wildcard: this is the blocker whose job is to
        # notice repos we do not recognise.
        qr/^cloudlinux-\$basearch-server-\$releasever$/,
        qr/^cloudlinux-(?:x86_64|aarch64|i386)-server-[0-9]+(?:-(?:source|debuginfo))?$/,

        qr/^cloudlinux-rollout(?:-[0-9]+)?$/,
        qr/^cloudlinux-ea4(?:-[0-9]+)?$/i,
        qr/^cloudlinux-ea4-rollout(?:-[0-9]+)?$/i,
        'cl-ea4',
        qr/^cl-mysql(?:-meta)?/,
        'mysqclient', 'mysql-debuginfo',
        'cl7h',
        qr/^repo\.cloudlinux\.com_/,
    );

    my @repos = $self->SUPER::vetted_yum_repo();
    push @repos, @vetted_cloudlinux_yum_repo;
    return @repos;
}

1;
