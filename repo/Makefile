TARGET    ?= aarch64-linux-gnu
DISTRO    := $(abspath $(CURDIR)/..)
VENDOR    := $(DISTRO)/vendor/packages
TOOL      := $(CURDIR)/tool
OUT       := $(CURDIR)/out
BUILD     := $(CURDIR)/build
CROSS_CC  ?= $(DISTRO)/toolchains/$(TARGET)/bin/$(TARGET)-gcc

export TARGET DISTRO CROSS_CC

.PHONY: all tools serve clean list host-tools

# Build target packages (for $TARGET). Host tools are built separately.
all: tools
	python3 build_package.py build

# Host-built helper tools used by the build system itself.
tools host-tools: $(TOOL)/pkgbuild $(TOOL)/packages

$(VENDOR)/Makefile:
	cd $(DISTRO) && git submodule update --init --depth=1 -- vendor/packages

$(TOOL)/pkgbuild $(TOOL)/packages: $(VENDOR)/Makefile
	mkdir -p $(TOOL)
	$(MAKE) -C $(VENDOR) clean
	$(MAKE) -C $(VENDOR) CC=cc packages pkgbuild
	cp $(VENDOR)/pkgbuild $(VENDOR)/packages $(TOOL)/

pkg-%: tools
	python3 build_package.py build $*

list:
	python3 build_package.py list

serve: all
	python3 -m http.server -d $(OUT)/$(TARGET) 8000

clean:
	rm -rf $(BUILD) $(OUT) $(TOOL)
