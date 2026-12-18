################################################################################
#
# qrtr
#
################################################################################

# Keep in sync with QRTR_COMMIT in versions.lock (tag v1.2).
QRTR_VERSION = b51ffaf22707b6000ecfb894c5b750f3bb7843b2
QRTR_SITE = https://github.com/linux-msm/qrtr.git
QRTR_SITE_METHOD = git
QRTR_LICENSE = BSD-3-Clause
QRTR_LICENSE_FILES = LICENSE
QRTR_INSTALL_STAGING = YES
QRTR_CONF_OPTS = -Dqrtr-ns=disabled -Dsystemd-service=disabled

$(eval $(meson-package))
