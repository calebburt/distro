TARGET    ?= aarch64-linux-gnu
ARCH      ?= arm64
SYSROOT   ?= $(CURDIR)/sysroots/$(TARGET)
BUILD     ?= $(CURDIR)/build/$(TARGET)
VENDOR    ?= $(CURDIR)/vendor
TOOLCHAIN ?= $(CURDIR)/toolchains/$(TARGET)
CROSS_CC  ?= $(TOOLCHAIN)/bin/$(TARGET)-gcc
CROSS_PREFIX ?= $(TOOLCHAIN)/bin/$(TARGET)-
CC        ?= gcc
NPROC     := $(shell nproc)

KERNEL_BUILD  ?= $(BUILD)/linux
KERNEL_CONFIG ?= defconfig
LINUX_SRC     := $(VENDOR)/linux
LINUX_IMAGE   := $(KERNEL_BUILD)/arch/arm64/boot/Image
MININIT_SRC   := $(CURDIR)/scripts/mininit.c
MININIT_BIN   := $(KERNEL_BUILD)/mininit
INITRAMFS     := $(KERNEL_BUILD)/initramfs.cpio.gz
QEMU          ?= qemu-system-aarch64
QEMU_MEM      ?= 1024
QEMU_ARGS     ?= -machine virt -cpu max -m $(QEMU_MEM) -nographic

# component -> git repo (latest commit only)
REPO_linux := https://github.com/torvalds/linux.git
REPO_glibc := git://sourceware.org/git/glibc.git
REPO_gcc   := https://gcc.gnu.org/git/gcc.git

CONF_glibc = --prefix=/usr --build=$(TARGET) --host=$(TARGET) --with-headers=$(SYSROOT)/usr/include --disable-werror
CONF_gcc   = --build=$(TARGET) --host=$(TARGET) --target=$(TARGET) --prefix=$(TOOLCHAIN) --with-sysroot=$(SYSROOT) --disable-multilib --disable-bootstrap --disable-nls --enable-languages=c

INSTALL_glibc = install_root="$(SYSROOT)"
INSTALL_gcc   =
BUILD_gcc  = all-gcc
INSTALL_TARGET_gcc = install-gcc

COMPONENTS = glibc gcc

.PHONY: all sysroot headers fetch kernel initramfs boot-qemu $(foreach c,$(COMPONENTS) linux,fetch-$(c) build-$(c) install-$(c)) clean

all: sysroot

# shallow-fetch latest commit for any component submodule
$(VENDOR)/%:
	git submodule update --init --depth=1 -- vendor/$*

fetch: $(addprefix $(VENDOR)/,linux $(COMPONENTS))
fetch-%: $(VENDOR)/% ;

$(BUILD)/.stamp-headers: | $(VENDOR)/linux
	mkdir -p $(dir $@)
	$(MAKE) -C $(VENDOR)/linux ARCH=$(ARCH) headers_install INSTALL_HDR_PATH="$(SYSROOT)/usr"
	touch $@

headers: $(BUILD)/.stamp-headers

define component_rules
$(BUILD)/$(1)/.stamp-configure: | $(VENDOR)/$(1)
	mkdir -p $(BUILD)/$(1)
	cd $(BUILD)/$(1) && $(VENDOR)/$(1)/configure $$(CONF_$(1))
	touch $$@

$(BUILD)/$(1)/.stamp-build: $(BUILD)/$(1)/.stamp-configure
	$$(MAKE) -C $(BUILD)/$(1) -j$$(NPROC) $$(or $$(BUILD_$(1)),all)
	touch $$@

$(BUILD)/$(1)/.stamp-install: $(BUILD)/$(1)/.stamp-build
	$$(MAKE) -C $(BUILD)/$(1) $$(INSTALL_$(1)) $$(or $$(INSTALL_TARGET_$(1)),install)
	touch $$@

build-$(1): $(BUILD)/$(1)/.stamp-build
install-$(1): $(BUILD)/$(1)/.stamp-install
endef

$(foreach c,$(COMPONENTS),$(eval $(call component_rules,$(c))))

SYSROOT_PKGS ?= all

.PHONY: repo-tools repo-packages sysroot-packages

repo-tools:
	$(MAKE) -C $(CURDIR)/repo tools

repo-packages: repo-tools
	$(MAKE) -C $(CURDIR)/repo

$(SYSROOT)/.stamp-packages: install-gcc
	$(MAKE) -C $(CURDIR)/repo TARGET=$(TARGET) CROSS_CC=$(CROSS_CC) tools
	$(MAKE) -C $(CURDIR)/repo TARGET=$(TARGET) CROSS_CC=$(CROSS_CC)
	@mkdir -p "$(SYSROOT)"
	PACKAGES_SERVER="file://$(abspath $(CURDIR)/repo/out/$(TARGET))" $(CURDIR)/repo/tool/packages setup --system --root "$(SYSROOT)"
	@for p in $(SYSROOT_PKGS); do \
		echo "==> installing $$p into $(SYSROOT)"; \
		PACKAGES_SERVER="file://$(abspath $(CURDIR)/repo/out/$(TARGET))" $(CURDIR)/repo/tool/packages install-system "$$p" --root "$(SYSROOT)"; \
	done
	touch $@

sysroot-packages: $(SYSROOT)/.stamp-packages

clean:
	rm -rf $(SYSROOT) $(BUILD) $(VENDOR) $(TOOLCHAIN)
	$(MAKE) -C $(CURDIR)/repo clean

.PHONY: $(SYSROOT)/bin $(SYSROOT)/lib

$(SYSROOT)/bin:
	ln -sfn usr/bin $@

$(SYSROOT)/lib:
	@if [ -d "$@" ] && [ ! -L "$@" ]; then \
		mkdir -p "$(SYSROOT)/usr/lib"; \
		mv "$@"/* "$(SYSROOT)/usr/lib/"; \
		rmdir "$@"; \
	fi
	ln -sfn usr/lib $@

# build order: headers -> glibc -> gcc
$(BUILD)/glibc/.stamp-configure: $(BUILD)/.stamp-headers
$(BUILD)/gcc/.stamp-configure: $(BUILD)/glibc/.stamp-install
sysroot: install-gcc $(SYSROOT)/bin $(SYSROOT)/lib $(SYSROOT)/.stamp-packages

BINUTILS_TOOLS := as ld objcopy objdump nm strip readelf ar ranlib size strings

$(TOOLCHAIN)/bin/$(TARGET)-ld: | install-gcc
	@for t in $(BINUTILS_TOOLS); do \
		dst="$(TOOLCHAIN)/bin/$(TARGET)-$$t"; \
		if [ ! -e "$$dst" ]; then \
			ln -s "$$(command -v $(TARGET)-$$t)" "$$dst"; \
		fi; \
	done

$(KERNEL_BUILD)/.stamp-config: $(CURDIR)/configs/linux-arm64.config | install-gcc $(VENDOR)/linux $(TOOLCHAIN)/bin/$(TARGET)-ld
	mkdir -p $(KERNEL_BUILD)
	$(MAKE) -C $(LINUX_SRC) ARCH=arm64 mrproper
	$(MAKE) -C $(LINUX_SRC) O=$(KERNEL_BUILD) ARCH=arm64 CROSS_COMPILE=$(CROSS_PREFIX) $(KERNEL_CONFIG)
	$(LINUX_SRC)/scripts/kconfig/merge_config.sh -m -O $(KERNEL_BUILD) $(KERNEL_BUILD)/.config $(CURDIR)/configs/linux-arm64.config
	$(MAKE) -C $(LINUX_SRC) O=$(KERNEL_BUILD) ARCH=arm64 CROSS_COMPILE=$(CROSS_PREFIX) olddefconfig
	touch $@

$(LINUX_IMAGE): $(KERNEL_BUILD)/.stamp-config | $(TOOLCHAIN)/bin/$(TARGET)-ld
	$(MAKE) -C $(LINUX_SRC) O=$(KERNEL_BUILD) ARCH=arm64 CROSS_COMPILE=$(CROSS_PREFIX) KCFLAGS='--param sprintf-fold-ltoa=0' Image

kernel: $(LINUX_IMAGE)

$(MININIT_BIN): $(MININIT_SRC)
	mkdir -p $(dir $@)
	$(CC) --sysroot=$(SYSROOT) -O2 -static -o $@ $<

mininit: $(MININIT_BIN)

$(KERNEL_BUILD)/rootfs: $(SYSROOT)/.stamp-packages $(MININIT_BIN)
	rm -rf $@
	mkdir -p $@
	rsync -a --exclude=.stamp-packages $(SYSROOT)/ $@/
	cp $(MININIT_BIN) $@/init
	ln -sf bash $@/bin/sh
	mkdir -p $@/run

$(INITRAMFS): $(KERNEL_BUILD)/rootfs
	cd $< && find . | cpio -o -H newc --quiet | gzip -9 > $@

initramfs: $(INITRAMFS)

boot-qemu: $(LINUX_IMAGE) $(INITRAMFS)
	$(QEMU) $(QEMU_ARGS) \
		-kernel $(LINUX_IMAGE) \
		-initrd $(INITRAMFS) \
		-append "console=ttyAMA0 init=/init"
