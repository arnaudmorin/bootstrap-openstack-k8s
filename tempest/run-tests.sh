#!/bin/bash
# Run Tempest against this OpenStack deployment, from k8s-0.
#
#
# Usage:
#   bash tempest/run-tests.sh                                     # smoke tests (default)
#   bash tempest/run-tests.sh --regex tempest.api.compute
#   bash tempest/run-tests.sh --regex tempest.api.identity.v3
#   bash tempest/run-tests.sh --recreate                          # rebuild the workspace + tempest.conf first
set -e

VENV=/opt/tempest
WS=/root/tempest-workspace

function title.print
{
    local string="$1"
    local stringw=$((77 - $(wc -L <<< "$string")))
    echo ""
    echo "|------------------------------------------------------------------------------|"
    echo -n "| $string"
    for i in $(seq 1 ${stringw}); do echo -n " " ; done
    echo "|"
    echo "|------------------------------------------------------------------------------|"
    echo ""
}

# Parse our own flags, then forward whatever is left to 'tempest run'.
# --recreate|-r : wipe and regenerate the workspace (and tempest.conf)
RECREATE=0
ARGS=()
for arg in "$@"; do
    case "$arg" in
        --recreate|-r) RECREATE=1 ;;
        *) ARGS+=("$arg") ;;
    esac
done
set -- "${ARGS[@]}"

# NOTE(arnaud) without an external network there is no floating IP to reach the
# servers, so tests that need to ssh into them must be skipped
# (use --recreate after adding an external network to run them again)
source /root/openrc_admin
NO_EXTERNAL_NET=0
if [ -z "$(openstack network list --external -f value -c ID)" ]; then
    NO_EXTERNAL_NET=1
fi

# venv
if [ ! -x "$VENV/bin/tempest" ]; then
    title.print "Creating venv (${VENV})"
    python3 -m venv "$VENV"
    "$VENV/bin/pip" install --upgrade pip
    "$VENV/bin/pip" install tempest os-testr python-tempestconf neutron-tempest-plugin mistral-tempest-tests manila-tempest-plugin designate-tempest-plugin
    ln -sf "$VENV/bin/tempest" /usr/local/bin/tempest
fi

# workspace (rebuilt when missing, or when --recreate was passed)
if [ "$RECREATE" = "1" ] || [ ! -f "$WS/etc/tempest.conf" ]; then
    title.print "Creating workspace (${WS})"
    rm -rf "$WS"
    rm -rf /root/.tempest/
    "$VENV/bin/tempest" init "$WS"

    # generate tempest.conf by discovering the running cloud as admin.
    title.print "Generating tempest.conf"
    OVERRIDES=(volume.storage_protocol nfs)
    # NOTE(arnaud) manila LVM driver: NFS only, no shrink
    OVERRIDES+=(share.enable_protocols nfs
                share.enable_ip_rules_for_protocols nfs
                share.capability_storage_protocol NFS_CIFS
                share.default_share_type_name default
                share.run_shrink_tests false
                share.run_revert_to_share_snapshot_tests true
                share.capability_revert_to_snapshot_support true
                share.run_mount_snapshot_tests true
                share.capability_mount_snapshot_support true)
    # NOTE(arnaud) tempest_roles is given to every test user, so a "reader"
    # would also be a member and the RBAC tests (e.g. designate) would fail
    OVERRIDES+=(auth.tempest_roles "")
    OVERRIDES+=(dns.nameservers 10.43.0.53:53
                dns_feature_enabled.api_admin true
                dns_feature_enabled.api_v2_quotas true
                dns_feature_enabled.enforce_new_defaults true)
    if [ "$NO_EXTERNAL_NET" = "1" ]; then
        echo "No external network, disabling validation (no ssh into servers)"
        OVERRIDES+=(validation.run_validation false)
    fi
    cd "$WS"
    "$VENV/bin/discover-tempest-config" \
        --create \
        --out etc/tempest.conf \
        "${OVERRIDES[@]}"
fi

# Run the tests (defaults to --smoke if no args are given)
if [ $# -eq 0 ]; then
    set -- --smoke
    # NOTE(arnaud) these neutron plugin tests create floating IPs even when
    # validation is disabled
    if [ "$NO_EXTERNAL_NET" = "1" ]; then
        set -- --smoke --exclude-regex 'test_tag\.Tag(Filter)?FloatingIpTestJSON'
    fi
fi
cd "$WS"
title.print "Run tempest ($VENV/bin/tempest run $*)"
# Don't abort on test failures -- we still want to produce the report -- but keep
# the real exit status to return at the end.
set +e
"$VENV/bin/tempest" run "$@"
rc=$?

# Build an HTML report from the last run's results.
title.print "Generating HTML report (${WS}/report.html)"
"$VENV/bin/stestr" last --subunit > last.subunit
"$VENV/bin/subunit2html" last.subunit report.html
set -e
echo "HTML report: ${WS}/report.html"

exit $rc
