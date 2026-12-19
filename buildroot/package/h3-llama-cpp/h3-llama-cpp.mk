################################################################################
#
# h3-llama-cpp
#
################################################################################

# Named h3-llama-cpp because Buildroot ships its own llama-cpp package at a
# different version; this one follows the pin in versions.lock.
# Keep in sync with LLAMACPP_COMMIT in versions.lock (release tag b13467).
H3_LLAMA_CPP_VERSION = ef5421c58de4dc8a16d43b920701f5e83589621c
H3_LLAMA_CPP_SITE = https://github.com/ggml-org/llama.cpp.git
H3_LLAMA_CPP_SITE_METHOD = git
H3_LLAMA_CPP_LICENSE = MIT
H3_LLAMA_CPP_LICENSE_FILES = LICENSE
H3_LLAMA_CPP_SUPPORTS_IN_SOURCE_BUILD = NO

# Offline device: no TLS/download support. Static libraries so the
# tools are self-contained and can also be copied to /data on their own.
# CPU features come from the Buildroot toolchain wrapper (see
# stable-diffusion-cpp.mk), so ggml's native CPU detection is disabled.
H3_LLAMA_CPP_CONF_OPTS = \
	-DBUILD_SHARED_LIBS=OFF \
	-DLLAMA_BUILD_TOOLS=ON \
	-DLLAMA_BUILD_TESTS=OFF \
	-DLLAMA_BUILD_EXAMPLES=OFF \
	-DLLAMA_BUILD_SERVER=ON \
	-DLLAMA_BUILD_APP=OFF \
	-DLLAMA_OPENSSL=OFF \
	-DGGML_NATIVE=OFF \
	-DGGML_OPENMP=OFF

# Per-device instruction set for ggml's CPU code (see buildroot/Config.in).
H3_LLAMA_CPP_GGML_ARM_ARCH = $(call qstrip,$(BR2_PACKAGE_H3_GGML_ARM_ARCH))
ifneq ($(H3_LLAMA_CPP_GGML_ARM_ARCH),)
H3_LLAMA_CPP_CONF_OPTS += -DGGML_CPU_ARM_ARCH=$(H3_LLAMA_CPP_GGML_ARM_ARCH)
endif

ifeq ($(BR2_PACKAGE_H3_LLAMA_CPP_VULKAN),y)
H3_LLAMA_CPP_DEPENDENCIES += vulkan-headers vulkan-loader spirv-headers
# glslc must come from the build host; vulkan-shaders-gen is built for the
# host by ggml's ExternalProject (CMAKE_CROSSCOMPILING path).
H3_LLAMA_CPP_GLSLC = $(shell command -v glslc)
ifeq ($(H3_LLAMA_CPP_GLSLC),)
$(error h3-llama-cpp: Vulkan backend needs glslc on the build host)
endif
H3_LLAMA_CPP_CONF_OPTS += \
	-DGGML_VULKAN=ON \
	-DVulkan_GLSLC_EXECUTABLE=$(H3_LLAMA_CPP_GLSLC)
else
H3_LLAMA_CPP_CONF_OPTS += -DGGML_VULKAN=OFF
endif

# Build and install only the tools used on the phone. llama-server gives the
# OpenAI-compatible local API (it listens on 127.0.0.1 unless told otherwise).
H3_LLAMA_CPP_MAKE_OPTS = llama-completion llama-bench llama-server

define H3_LLAMA_CPP_INSTALL_TARGET_CMDS
	for t in llama-completion llama-bench llama-server; do \
		f="$$(find $(H3_LLAMA_CPP_BUILDDIR) -type f -name $$t -perm -u+x | head -n1)"; \
		test -n "$$f" || { echo "h3-llama-cpp: $$t was not built" >&2; exit 1; }; \
		$(INSTALL) -D -m 0755 "$$f" $(TARGET_DIR)/usr/bin/$$t || exit 1; \
	done
endef

$(eval $(cmake-package))
