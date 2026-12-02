#!/bin/bash

set -ouex pipefail

# Copy the contents of system_files/ of the git repo to /
cp -avf "/ctx/system_files"/. /

### Install packages

# Packages can be installed from any enabled yum repo on the image.
# RPMfusion repos are available by default in ublue main images
# List of rpmfusion packages can be found here:
# https://mirrors.rpmfusion.org/mirrorlist?path=free/fedora/updates/43/x86_64/repoview/index.html&protocol=https&redirect=1

# Brave Origin, from Brave's official RPM repository
# https://brave.com/origin/linux/
#
# Brave installs into /opt/brave.com. On Aurora, /opt is a symlink to /var/opt,
# and /var is not shipped by image updates. So, like rpm-ostree does for layered
# packages, move the files into /usr/lib/opt (part of the image) and let
# systemd-tmpfiles link /var/opt/brave.com back to it at boot.
mkdir -p /var/opt
curl -fsSLo /etc/yum.repos.d/brave-browser.repo \
    https://brave-browser-rpm-release.s3.brave.com/brave-browser.repo
dnf5 install -y brave-origin
mkdir -p /usr/lib/opt
mv /var/opt/brave.com /usr/lib/opt/brave.com
# The files no longer match the paths in the RPM database, so tell the
# rechunker to keep them in a layer of their own (smaller Brave updates).
# https://coreos.github.io/rpm-ostree/build-chunked-oci
setfattr -n user.component -v brave-origin /usr/lib/opt/brave.com
echo 'L /var/opt/brave.com - - - - /usr/lib/opt/brave.com' \
    > /usr/lib/tmpfiles.d/brave-origin.conf
# Leave the repo disabled on the final image: updates come from image rebuilds
sed -i 's/^enabled=1/enabled=0/' /etc/yum.repos.d/brave-browser.repo

# Use a COPR Example:
#
# dnf5 -y copr enable ublue-os/staging
# dnf5 -y install package
# Disable COPRs so they don't end up enabled on the final image:
# dnf5 -y copr disable ublue-os/staging

#### Example for enabling a System Unit File
#
# systemctl enable podman.socket

### Signature verification for this image
# CI signs every image with cosign (see .github/workflows/build.yml). Ship the
# public key and a policy that requires that signature, so that a system
# rebased to ostree-image-signed:docker://ghcr.io/petit-blaireau/aurora:latest
# refuses any update that is not signed with our key.
IMAGE_REPO="ghcr.io/petit-blaireau/aurora"
KEY_PATH="/usr/lib/pki/containers/petit-blaireau-aurora.pub"
install -Dm644 /ctx/cosign.pub "${KEY_PATH}"

# Tell container tools to fetch the cosign signature stored next to the image
mkdir -p /etc/containers/registries.d
cat > /etc/containers/registries.d/petit-blaireau-aurora.yaml <<EOF
docker:
  ${IMAGE_REPO}:
    use-sigstore-attachments: true
EOF

# Add our repository to the policy shipped by the base image
POLICY=/usr/share/containers/policy.json
jq --arg repo "${IMAGE_REPO}" --arg key "${KEY_PATH}" \
    '.transports.docker[$repo] = [{
        type: "sigstoreSigned",
        keyPath: $key,
        signedIdentity: {type: "matchRepository"}
    }]' "${POLICY}" > /tmp/policy.json
mv /tmp/policy.json "${POLICY}"
chmod 644 "${POLICY}"
