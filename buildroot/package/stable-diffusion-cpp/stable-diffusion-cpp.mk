################################################################################
#
# stable-diffusion-cpp
#
################################################################################

# Keep in sync with SDCPP_COMMIT in versions.lock.
STABLE_DIFFUSION_CPP_VERSION = 5fdf590e4aa44598bdaeec3fbfa956aaed98b609
STABLE_DIFFUSION_CPP_SITE = https://github.com/leejet/stable-diffusion.cpp.git
STABLE_DIFFUSION_CPP_SITE_METHOD = git
# ggml, libwebp and libwebm are submodules (cutlass and the web frontend are
# fetched too but not built: CUDA is off and SD_SERVER_BUILD_FRONTEND=OFF).
STABLE_DIFFUSION_CPP_GIT_SUBMODULES = YES
STABLE_DIFFUSION_CPP_LICENSE = MIT
STABLE_DIFFUSION_CPP_LICENSE_FILES = LICENSE
STABLE_DIFFUSION_CPP_SUPPORTS_IN_SOURCE_BUILD = NO

# Offline device: no TLS/download support. CPU features come from the
# Buildroot toolchain wrapper (the per-device CPU type in
# device/<device>/buildroot.config) unless the device sets an exact ggml -march,
# so ggml's native CPU detection is disabled.
STABLE_DIFFUSION_CPP_CONF_OPTS = \
	-DSD_BUILD_EXAMPLES=ON \
	-DSD_OPENSSL=OFF \
	-DSD_BUILD_PCH=OFF \
	-DSD_SERVER_BUILD_FRONTEND=OFF \
	-DSD_WEBP=ON \
	-DSD_WEBM=ON \
	-DGGML_NATIVE=OFF \
	-DGGML_OPENMP=OFF

# Per-device instruction set for ggml's CPU code (see buildroot/Config.in).
STABLE_DIFFUSION_CPP_GGML_ARM_ARCH = $(call qstrip,$(BR2_PACKAGE_H3_GGML_ARM_ARCH))
ifneq ($(STABLE_DIFFUSION_CPP_GGML_ARM_ARCH),)
STABLE_DIFFUSION_CPP_CONF_OPTS += -DGGML_CPU_ARM_ARCH=$(STABLE_DIFFUSION_CPP_GGML_ARM_ARCH)
endif

ifeq ($(BR2_PACKAGE_STABLE_DIFFUSION_CPP_VULKAN),y)
STABLE_DIFFUSION_CPP_DEPENDENCIES += vulkan-headers vulkan-loader spirv-headers
# glslc must come from the build host; vulkan-shaders-gen is built for the
# host by ggml's ExternalProject (CMAKE_CROSSCOMPILING path).
STABLE_DIFFUSION_CPP_GLSLC = $(shell command -v glslc)
ifeq ($(STABLE_DIFFUSION_CPP_GLSLC),)
$(error stable-diffusion-cpp: Vulkan backend needs glslc on the build host)
endif
STABLE_DIFFUSION_CPP_CONF_OPTS += \
	-DSD_VULKAN=ON \
	-DVulkan_GLSLC_EXECUTABLE=$(STABLE_DIFFUSION_CPP_GLSLC) \
	-DGGML_BUILD_TESTS=ON

# ggml's own backend test (Phase 3, gate P3.3): runs every operation on the
# Vulkan backend and on the CPU and compares the results; "perf" mode times
# them. Built from the pinned ggml, so it tests exactly the code sd-cli uses.
define STABLE_DIFFUSION_CPP_INSTALL_BACKEND_TEST
	$(INSTALL) -D -m 0755 \
		$$(find $(STABLE_DIFFUSION_CPP_BUILDDIR) -type f -name test-backend-ops | head -n1) \
		$(TARGET_DIR)/usr/bin/test-backend-ops
endef
STABLE_DIFFUSION_CPP_POST_INSTALL_TARGET_HOOKS += STABLE_DIFFUSION_CPP_INSTALL_BACKEND_TEST
else
STABLE_DIFFUSION_CPP_CONF_OPTS += -DSD_VULKAN=OFF
endif

$(eval $(cmake-package))
