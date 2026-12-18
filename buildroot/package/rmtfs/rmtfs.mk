################################################################################
#
# rmtfs
#
################################################################################

# Keep in sync with RMTFS_COMMIT in versions.lock (tag v1.3).
RMTFS_VERSION = b30a3eb38f9af283f18dbd3c7755653efc52c094
RMTFS_SITE = https://github.com/linux-msm/rmtfs.git
RMTFS_SITE_METHOD = git
RMTFS_LICENSE = BSD-3-Clause
RMTFS_LICENSE_FILES = LICENSE
RMTFS_DEPENDENCIES = qrtr

# The default build needs libudev, which a BusyBox mdev system does not have.
# The source's ANDROID variant reads the same two values straight from
# /sys/class/rmtfs/qcom_rmtfs_mem1/ instead; it only assumes bionic's
# <sys/endian.h>, which glibc calls <endian.h>.
define RMTFS_USE_GLIBC_ENDIAN_H
	$(SED) 's,<sys/endian.h>,<endian.h>,' $(@D)/sharedmem.c
endef
RMTFS_POST_PATCH_HOOKS += RMTFS_USE_GLIBC_ENDIAN_H

# Compiled directly: the upstream Makefile links libudev and regenerates
# qmi_rmtfs.c with qmic whenever file timestamps say so.
RMTFS_SRCS = qmi_rmtfs.c rmtfs.c rproc.c sharedmem.c storage.c util.c

define RMTFS_BUILD_CMDS
	cd $(@D) && $(TARGET_CC) $(TARGET_CFLAGS) -Wall -DANDROID \
		-o rmtfs $(RMTFS_SRCS) $(TARGET_LDFLAGS) -lqrtr -lpthread
endef

define RMTFS_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/rmtfs $(TARGET_DIR)/usr/bin/rmtfs
endef

$(eval $(generic-package))
