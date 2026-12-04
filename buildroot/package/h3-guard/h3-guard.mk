################################################################################
#
# h3-guard
#
################################################################################

H3_GUARD_VERSION = 1.0
H3_GUARD_SITE = $(BR2_EXTERNAL_H3_PATH)/../inference/engine/guard
H3_GUARD_SITE_METHOD = local
H3_GUARD_LICENSE = MIT
H3_GUARD_LICENSE_FILES = LICENSE

define H3_GUARD_BUILD_CMDS
	$(TARGET_MAKE_ENV) $(MAKE) -C $(@D) \
		CC="$(TARGET_CC)" \
		CFLAGS="$(TARGET_CFLAGS)" \
		LDFLAGS="$(TARGET_LDFLAGS)"
endef

define H3_GUARD_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/h3-guard $(TARGET_DIR)/usr/bin/h3-guard
endef

$(eval $(generic-package))
