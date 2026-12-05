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

# Offline device: no TLS/download support. NEON/dotprod/fp16 come from the
# Buildroot toolchain wrapper (the per-device CPU type, e.g. BR2_cortex_a76_a55
# => -mcpu=cortex-a76.cortex-a55, BR2_cortex_a75_a55 for the OnePlus 6T),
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
	-DVulkan_GLSLC_EXECUTABLE=$(STABLE_DIFFUSION_CPP_GLSLC)
else
STABLE_DIFFUSION_CPP_CONF_OPTS += -DSD_VULKAN=OFF
endif

$(eval $(cmake-package))
