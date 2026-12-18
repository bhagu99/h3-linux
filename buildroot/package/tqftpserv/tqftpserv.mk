################################################################################
#
# tqftpserv
#
################################################################################

# Keep in sync with TQFTPSERV_COMMIT in versions.lock (tag v1.3).
TQFTPSERV_VERSION = b31de6db4f31d09119293203d39636b827f16321
TQFTPSERV_SITE = https://github.com/linux-msm/tqftpserv.git
TQFTPSERV_SITE_METHOD = git
TQFTPSERV_LICENSE = BSD-3-Clause
TQFTPSERV_LICENSE_FILES = LICENSE
TQFTPSERV_DEPENDENCIES = qrtr zstd

$(eval $(meson-package))
