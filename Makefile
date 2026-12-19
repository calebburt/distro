TARGET    ?= $(shell $(CC) -dumpmachine)
ARCH      ?= arm64
SYSROOT   ?= $(CURDIR)/sysroots/$(TARGET)
BUILD     ?= $(CURDIR)/build/$(TARGET)
VENDOR    ?= $(CURDIR)/vendor
TOOLCHAIN ?= $(CURDIR)/toolchains/$(TARGET)
CC        ?= gcc
NPROC     := $(shell nproc)

# component -> git repo (latest commit only)
REPO_linux := https://github.com/torvalds/linux.git
REPO_glibc := git://sourceware.org/git/glibc.git
REPO_gcc   := https://gcc.gnu.org/git/gcc.git

CONF_glibc = --prefix=/usr --build=$(TARGET) --host=$(TARGET) --with-headers=$(SYSROOT)/usr/include --disable-werror
CONF_gcc   = --build=$(TARGET) --host=$(TARGET) --target=$(TARGET) --prefix=$(TOOLCHAIN) --with-sysroot=$(SYSROOT) --disable-multilib --enable-languages=c

INSTALL_glibc = install_root="$(SYSROOT)"
INSTALL_gcc   =

COMPONENTS = glibc gcc

.PHONY: all sysroot headers fetch $(foreach c,$(COMPONENTS) linux,fetch-$(c) build-$(c) install-$(c))

all: sysroot

# shallow-fetch latest commit for any component submodule
$(VENDOR)/%:
	git submodule update --init --depth=1 -- vendor/$*

fetch: $(addprefix $(VENDOR)/,linux $(COMPONENTS))
fetch-%: $(VENDOR)/% ;

headers: | $(VENDOR)/linux
	$(MAKE) -C $(VENDOR)/linux ARCH=$(ARCH) headers_install INSTALL_HDR_PATH="$(SYSROOT)/usr"

define component_rules
build-$(1): | $(VENDOR)/$(1)
	mkdir -p $(BUILD)/$(1)
	cd $(BUILD)/$(1) && test -f Makefile || $(VENDOR)/$(1)/configure $$(CONF_$(1))
	$$(MAKE) -C $(BUILD)/$(1) -j$$(NPROC)

install-$(1): build-$(1)
	$$(MAKE) -C $(BUILD)/$(1) $$(INSTALL_$(1)) install
endef

$(foreach c,$(COMPONENTS),$(eval $(call component_rules,$(c))))

# build order: headers -> glibc -> gcc
install-glibc: headers
install-gcc: install-glibc
sysroot: install-gcc
