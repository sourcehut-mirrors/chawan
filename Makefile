# Public variables.
NIM ?= nim
NIMC ?= $(NIM) c
OBJDIR ?= .obj
OUTDIR ?= target
# These paths are quoted in recipes.
PREFIX ?= /usr/local
MANPREFIX ?= $(PREFIX)/share/man
MANPREFIX1 ?= $(MANPREFIX)/man1
MANPREFIX5 ?= $(MANPREFIX)/man5
MANPREFIX7 ?= $(MANPREFIX)/man7
TARGET ?= release
PANDOC ?= pandoc
PKG_CONFIG ?= pkg-config

# Note: this is not a real shell substitution.
# The default setting is at {the binary's path}/../libexec/chawan.
# You may override it with any path if your system does not have a libexec
# directory.
# (This way, `cha' can be directly executed without installation.)
LIBEXECDIR ?= \$$CHA_BIN_DIR/../libexec/chawan

# I won't take this from the environment for obvious reasons. Please override it
# in the make command if you must, or (preferably) fix your environment so it's
# not needed.
DANGER_DISABLE_SANDBOX = 0

# Private variables.
# If overridden, take libexecdir that was specified.
# Otherwise, just install to libexec/chawan.
ifeq ($(LIBEXECDIR),\$$CHA_BIN_DIR/../libexec/chawan)
LIBEXECDIR_CHAWAN = "$(DESTDIR)$(PREFIX)/libexec/chawan"
else
LIBEXECDIR_CHAWAN = $(LIBEXECDIR)
endif

# Static linking.
STATIC_LINK ?= 0

# These paths are quoted in recipes.
OUTDIR_TARGET = $(OUTDIR)/$(TARGET)
OUTDIR_BIN = $(OUTDIR_TARGET)/bin
OUTDIR_LIBEXEC = $(OUTDIR_TARGET)/libexec/chawan
OUTDIR_CGI_BIN = $(OUTDIR_LIBEXEC)/cgi-bin
OUTDIR_MAN = $(OUTDIR_TARGET)/share/man

# Force a poll implementation.  0 - do not force, 1 - poll, 2 - select.
# This is an intentionally undocumented debugging flag; open a ticket if
# you need it on a certain system, because it has subtle issues without
# platform-specific adjustments.
FORCE_POLL_MODE ?= 0

chac_flags =

embed_startup = 0

# Nim compiler flags
ifeq ($(TARGET),debug)
FLAGS += -d:debug --debugger:native
CFLAGS += -DDUMP_LEAKS=1
else ifeq ($(TARGET),release)
embed_startup = 1
chac_flags = -s
FLAGS += -d:release -d:strip -d:lto
else ifeq ($(TARGET),release-nolto)
embed_startup = 1
chac_flags = -s
FLAGS += -d:release -d:strip
else ifeq ($(TARGET),release0)
FLAGS += -d:release --stacktrace:on
else ifeq ($(TARGET),release1)
FLAGS += -d:release --debugger:native
else ifeq ($(TARGET),asan)
CFLAGS += -fsanitize=address -DDUMP_LEAKS=1 -D__SANITIZE_ADDRESS__
LDFLAGS += -fsanitize=address
FLAGS += -d:debug --debugger:native -d:useMalloc
DANGER_DISABLE_SANDBOX = 1
endif

ifeq ($(embed_startup),1)
embed_script = $(OBJDIR)/init.jsb
scripts =
FLAGS += -d:embedStartup
script_target = $(OBJDIR)/%.jsb
else
embed_script =
scripts = init.jsb
script_target = $(OUTDIR_LIBEXEC)/%.jsb
endif
# used because past versions installed init.jsb for release builds too
scripts_uninstall = init.jsb

ssl_link = http https gemini sftp
tohtml_link = gopher2html md2html ansi2html gmi2html dirlist2html img2html

protocols_bin = file ftp gopher finger man spartan chabookmark stbi jebp sixel \
	canvas resize nanosvg ssl
converters_bin = uri2html tohtml
tools_bin = urlenc nc
protocols = $(protocols_bin) $(ssl_link)
converters = $(converters_bin) $(tohtml_link)
tools = $(tools_bin) urldec

ifeq ($(STATIC_LINK),1)
LDFLAGS += -static
endif

ifeq ($(FORCE_POLL_MODE),2)
# for seccomp
CFLAGS += -DCHA_FORCE_SELECT
endif

FLAGS += $(foreach flag,$(CFLAGS),-t:$(flag))
FLAGS += $(foreach flag,$(LDFLAGS),-l:$(flag))

FLAGS += -d:disableSandbox=$(DANGER_DISABLE_SANDBOX)
FLAGS += -d:forcePollMode=$(FORCE_POLL_MODE)

ssl_libs = libssl libcrypto libbrotlidec libbrotlicommon libssh2
ssl_flags = $(FLAGS)
ssl_cflags := $(shell $(PKG_CONFIG) --cflags $(ssl_libs) || echo _cha_error)
ifeq ($(ssl_cflags),_cha_error)
$(error failed to find some dependencies)
endif
ssl_ldflags := $(shell $(PKG_CONFIG) --libs $(ssl_libs) || echo _cha_error)
ifeq ($(ssl_ldflags),_cha_error)
$(error failed to find some dependencies)
endif
ssl_flags += $(foreach flag,$(ssl_cflags),-t:$(flag))
ssl_flags += $(foreach flag,$(ssl_ldflags),-l:$(flag))

export CC CFLAGS LDFLAGS PANDOC

binaries = $(OUTDIR_BIN)/cha $(OUTDIR_BIN)/mancha
binaries += $(foreach bin,$(protocols),$(OUTDIR_CGI_BIN)/$(bin))
binaries += $(foreach bin,$(converters),$(OUTDIR_LIBEXEC)/$(bin))
binaries += $(foreach bin,$(tools),$(OUTDIR_LIBEXEC)/$(bin))
binaries += $(foreach bin,$(scripts),$(OUTDIR_LIBEXEC)/$(bin))

.PHONY: all
all: $(binaries)
	ln -sf "$(OUTDIR)/$(TARGET)/bin/cha" cha

ifeq ($(shell uname), Linux)
chaseccomp = lib/chaseccomp/chaseccomp.o

lib/chaseccomp/chaseccomp.o: .FORCE
	(cd lib/chaseccomp && $(MAKE))
endif

lib/quickjs/libquickjs.a: .FORCE
	(cd lib/quickjs && $(MAKE))

lib/quickjs/libregexp.a: lib/quickjs/libquickjs.a

.FORCE:

twtstr = src/utils/twtstr.nim src/utils/opt.nim src/utils/assert.nim
cowstr = $(twtstr) src/utils/cowstr.nim src/utils/cowstr.c src/js/constcharp.nim
dynstream = src/io/dynstream.nim
chafile = src/io/chafile.nim $(dynstream) $(cowstr)
chaos = src/utils/chaos.nim $(twtstr)
connectionerror = src/server/connectionerror.nim
lcgi = $(chaos) $(chafile) $(sandbox) $(connectionerror) adapter/protocol/lcgi.nim
lcgi_ssl = $(lcgi) adapter/protocol/lcgi_ssl.nim
sandbox = src/utils/sandbox.nim $(chaseccomp)
tinfl = adapter/protocol/tinfl.h

quickjs_flags = -l:-lm -l:-Llib/quickjs -l:-lquickjs -d:chaCowWithJS
libregexp_flags = -l:-lm -l:-Llib/quickjs -l:-lregexp

# lib/*0 has a 0 so that it doesn't conflict with the old submodules.
# git can't deal with this, it seems.
$(OUTDIR_BIN)/cha: src/*.nim src/*/*.nim src/*/*.c res/chawan.html res/license.md \
		res/quirk.css res/ua.css res/version lib/chame0/chame/* \
		lib/quickjs/libquickjs.a $(chaseccomp) res/charwidth_gen.nim \
		nim.cfg $(embed_script)
	@mkdir -p "$(OUTDIR_BIN)"
	$(NIMC) --nimcache:"$(OBJDIR)/$(TARGET)/cha" $(quickjs_flags) \
		-d:libexecPath=$(LIBEXECDIR) \
                -d:chaVersion=$(shell cat res/version) $(FLAGS) \
                -o:"$(OUTDIR_BIN)/cha" src/main.nim

$(OUTDIR_BIN)/mancha: adapter/tools/mancha
	@mkdir -p "$(OUTDIR_BIN)"
	install -m755 $< "$(OUTDIR_BIN)"

res/chawan.html: res/chawan.html.in res/version
	sed "s/%CHA_VERSION%/$$(cat res/version)/g" $< > $@~
	mv $@~ $@

unicode_version = 18.0.0

.PHONY: unicode_gen
unicode_gen:
	@printf 'Download EastAsianWidth.txt from www.unicode.org? (y/n) '
	@read res; if test "$$res" = "y"; then \
	cha -d 'https://www.unicode.org/Public/$(unicode_version)/ucd/EastAsianWidth.txt' >res/EastAsianWidth.txt; \
	fi
	$(NIMC) --nimcache:"$(OBJDIR)/charwidth_gen_cache" -d:danger -o:"$(OBJDIR)/gencharwidth" res/gencharwidth.nim
	$(OBJDIR)/gencharwidth > res/charwidth_gen.nim~
	mv res/charwidth_gen.nim~ res/charwidth_gen.nim

$(OUTDIR_CGI_BIN)/man: $(lcgi) src/utils/lrewrap.nim src/js/libregexp.nim \
	lib/quickjs/libregexp.a
$(OUTDIR_CGI_BIN)/file: $(lcgi)
$(OUTDIR_CGI_BIN)/ftp: $(lcgi)
$(OUTDIR_CGI_BIN)/ssl: adapter/protocol/http.nim adapter/protocol/gemini.nim \
	adapter/protocol/sftp.nim $(lcgi_ssl) $(sandbox) $(tinfl)
$(OUTDIR_CGI_BIN)/stbi: adapter/img/stbi.nim adapter/img/stb_image.h \
	adapter/img/stb_image_write.h $(lcgi)
$(OUTDIR_CGI_BIN)/jebp: adapter/img/jebp.h $(lcgi)
$(OUTDIR_CGI_BIN)/sixel: src/css/color.nim $(lcgi)
$(OUTDIR_CGI_BIN)/canvas: src/html/path.nim src/io/packetreader.nim \
	src/css/color.nim adapter/img/stb_image.h $(lcgi)
$(OUTDIR_CGI_BIN)/resize: adapter/img/stb_image_resize.h $(lcgi)
$(OUTDIR_CGI_BIN)/nanosvg: adapter/img/nanosvg.nim adapter/img/nanosvg.h \
	adapter/img/nanosvgrast.h $(lcgi)
$(OUTDIR_LIBEXEC)/urlenc: $(twtstr) $(chafile) $(chaos)
$(OUTDIR_LIBEXEC)/nc: $(lcgi)
$(OUTDIR_LIBEXEC)/tohtml: adapter/format/ansi2html.nim adapter/format/dirlist2html.nim \
	adapter/format/gmi2html.nim adapter/format/gopher2html.nim \
	adapter/format/md2html.nim adapter/format/img2html.nim \
	$(twtstr) $(chafile) $(dynstream) $(chaos) $(cowstr) src/css/color.nim \
	src/utils/cowstr.nim

$(foreach it,$(ssl_link),$(OUTDIR_CGI_BIN)/$(it)): $(OUTDIR_CGI_BIN)/ssl
	(cd "$(OUTDIR_CGI_BIN)" && ln -sf ssl $(notdir $@))

$(foreach it,$(tohtml_link),$(OUTDIR_LIBEXEC)/$(it)): $(OUTDIR_LIBEXEC)/tohtml
	(cd "$(OUTDIR_LIBEXEC)" && ln -sf tohtml $(notdir $@))

$(OUTDIR_CGI_BIN)/%: adapter/protocol/%.nim adapter/nim.cfg
	@mkdir -p "$(OUTDIR_CGI_BIN)"
	$(NIMC) $(FLAGS) --nimcache:"$(OBJDIR)/$(TARGET)/$(notdir $@)" -o:"$@" $<

$(OUTDIR_CGI_BIN)/man: adapter/protocol/man.nim adapter/nim.cfg
	@mkdir -p "$(OUTDIR_CGI_BIN)"
	$(NIMC) $(FLAGS) --nimcache:"$(OBJDIR)/$(TARGET)/$(notdir $@)" \
		$(libregexp_flags) $(FLAGS) -o:"$@" $<

$(OUTDIR_CGI_BIN)/ssl: adapter/protocol/ssl.nim adapter/nim.cfg
	@mkdir -p "$(OUTDIR_CGI_BIN)"
	rm -rf "$(OBJDIR)/$(TARGET)/$(notdir $@)"
	$(NIMC) $(ssl_flags) --nimcache:"$(OBJDIR)/$(TARGET)/$(notdir $@)" -o:"$@" $<

$(OUTDIR_CGI_BIN)/%: adapter/protocol/%
	@mkdir -p "$(OUTDIR_CGI_BIN)"
	install -m755 $< "$(OUTDIR_CGI_BIN)"

$(OUTDIR_LIBEXEC)/%: adapter/format/%
	@mkdir -p "$(OUTDIR_LIBEXEC)"
	install -m755 $< "$(OUTDIR_LIBEXEC)"

$(OUTDIR_CGI_BIN)/%: adapter/img/%.nim adapter/nim.cfg
	@mkdir -p "$(OUTDIR_CGI_BIN)"
	rm -rf "$(OBJDIR)/$(TARGET)/$(notdir $@)"
	$(NIMC) $(FLAGS) --nimcache:"$(OBJDIR)/$(TARGET)/$(notdir $@)" -o:"$@" $<

$(OUTDIR_LIBEXEC)/%: adapter/format/%.nim adapter/nim.cfg
	@mkdir -p "$(OUTDIR_LIBEXEC)"
	$(NIMC) $(FLAGS) --nimcache:"$(OBJDIR)/$(TARGET)/$(notdir $@)" -o:"$@" $<

$(OUTDIR_LIBEXEC)/%: adapter/tools/%.nim adapter/nim.cfg
	@mkdir -p "$(OUTDIR_LIBEXEC)"
	$(NIMC) $(FLAGS) --nimcache:"$(OBJDIR)/$(TARGET)/$(notdir $@)" -o:"$@" $<

$(OUTDIR_LIBEXEC)/urldec: $(OUTDIR_LIBEXEC)/urlenc
	(cd "$(OUTDIR_LIBEXEC)" && ln -sf urlenc urldec)

# A separate variable so that cross-compilation works in the common case.
# Use this if for some reason `nim c` doesn't work at all without passing
# some flags.
FLAGS_FOR_BUILD += $(foreach flag,$(HOSTCFLAGS),-t:$(flag))
FLAGS_FOR_BUILD += $(foreach flag,$(HOSTLDFLAGS),-l:$(flag))

$(OBJDIR)/chac: src/chac.nim src/js/* lib/quickjs/libquickjs.a $(cowstr)
	$(NIMC) $(quickjs_flags) $(FLAGS_FOR_BUILD) \
		--nimcache:"$(OBJDIR)/chac_cache" -o:$@ $<

$(script_target): src/%.js $(OBJDIR)/chac
	$(OBJDIR)/chac $(chac_flags) $< $@

doc/%.1: doc/%.md md2man
	./md2man $< > $@~
	mv $@~ $@

doc/cha-%.5: doc/%.md md2man
	./md2man $< > $@~
	mv $@~ $@

doc/cha-%.7: doc/%.md md2man
	./md2man $< > $@~
	mv $@~ $@

.PHONY: clean
clean:
	rm -rf "$(OBJDIR)/$(TARGET)" "$(OBJDIR)/chac_cache" "$(OBJDIR)/chagashi_test"
	for name in $(test_names); do rm -rf "$(OBJDIR)/test_$$name"; rm -f test/nim/$$name; done
	rm -f "$(OBJDIR)/chac" test/nim/toklab test/charset/basic test/charset/data test/net/run
	(cd lib/chaseccomp && $(MAKE) clean)
	(cd lib/quickjs && $(MAKE) clean)

.PHONY: distclean
distclean: clean
	rm -rf "$(OUTDIR)"
	(cd lib/quickjs && $(MAKE) distclean)

manpages1 = cha.1 mancha.1
manpages5 = cha-config.5 cha-mailcap.5 cha-mime.types.5 cha-cgi.5 \
	cha-urimethodmap.5
manpages7 = cha-protocols.7 cha-api.7 cha-troubleshooting.7 cha-image.7 cha-css.7 cha-terminal.7

manpages = $(manpages1) $(manpages5) $(manpages7)

.PHONY: manpage
manpage: $(manpages:%=doc/%)

.PHONY: install
install:
	mkdir -p "$(DESTDIR)$(PREFIX)/bin"
	install -m755 "$(OUTDIR_BIN)/cha" "$(DESTDIR)$(PREFIX)/bin"
	install -m755 "$(OUTDIR_BIN)/mancha" "$(DESTDIR)$(PREFIX)/bin"
# intentionally not quoted
	mkdir -p $(LIBEXECDIR_CHAWAN)/cgi-bin
	for f in $(protocols_bin); do \
	install -m755 "$(OUTDIR_CGI_BIN)/$$f" $(LIBEXECDIR_CHAWAN)/cgi-bin; \
	done
	for f in $(converters_bin) $(tools_bin) $(scripts); \
	do install -m755 "$(OUTDIR_LIBEXEC)/$$f" $(LIBEXECDIR_CHAWAN); \
	done
	(cd $(LIBEXECDIR_CHAWAN) && ln -sf urlenc urldec)
	for f in $(ssl_link); do (cd $(LIBEXECDIR_CHAWAN)/cgi-bin && ln -sf ssl "$$f"); done
	for f in $(tohtml_link); do (cd $(LIBEXECDIR_CHAWAN) && ln -sf tohtml "$$f"); done
	mkdir -p "$(DESTDIR)$(MANPREFIX1)"
	for f in $(manpages1); do install -m644 "doc/$$f" "$(DESTDIR)$(MANPREFIX1)"; done
	mkdir -p "$(DESTDIR)$(MANPREFIX5)"
	for f in $(manpages5); do install -m644 "doc/$$f" "$(DESTDIR)$(MANPREFIX5)"; done
	mkdir -p "$(DESTDIR)$(MANPREFIX7)"
	for f in $(manpages7); do install -m644 "doc/$$f" "$(DESTDIR)$(MANPREFIX7)"; done

.PHONY: uninstall
uninstall:
	rm -f "$(DESTDIR)$(PREFIX)/bin/cha"
	rm -f "$(DESTDIR)$(PREFIX)/bin/mancha"
# intentionally not quoted
	for f in $(protocols); do rm -f $(LIBEXECDIR_CHAWAN)/cgi-bin/$$f; done
	for f in $(converters) $(tools) $(scripts_uninstall); do rm -f $(LIBEXECDIR_CHAWAN)/$$f; done
# We only want to uninstall binaries that the main distribution
# includes or has ever included, but not those that the user might have
# added.  Some of these cannot be directly derived from our variables:
# * png has been removed in favor of stbi
# * data, about have been moved back into the main binary
# * gmifetch has been replaced by gemini
# * cha-finger has been renamed to finger
	rm -f $(LIBEXECDIR_CHAWAN)/cgi-bin/about
	rm -f $(LIBEXECDIR_CHAWAN)/cgi-bin/cha-finger
	rm -f $(LIBEXECDIR_CHAWAN)/cgi-bin/data
	rm -f $(LIBEXECDIR_CHAWAN)/cgi-bin/gmifetch
	rm -f $(LIBEXECDIR_CHAWAN)/cgi-bin/png
	rmdir $(LIBEXECDIR_CHAWAN)/cgi-bin || true
	rmdir $(LIBEXECDIR_CHAWAN) || true
	for f in $(manpages7); do rm -f "$(DESTDIR)$(MANPREFIX7)/$$f"; done
	for f in $(manpages5); do rm -f "$(DESTDIR)$(MANPREFIX5)/$$f"; done
# moved to section 7 (and localcgi renamed to just cgi)
	for f in cha-protocols.5 cha-api.5 cha-troubleshooting.5 cha-image.5 cha-localcgi.5; do rm -f "$(DESTDIR)$(MANPREFIX5)/$$f"; done
	for f in $(manpages1); do rm -f "$(DESTDIR)$(MANPREFIX1)/$$f"; done

test_flags = --verbosity:0 -d:test -t:-DDUMP_LEAKS=1
ifeq ($(TEST_ASAN),1)
test_flags += -d:useMalloc -t:-fsanitize=address -t:-D__SANITIZE_ADDRESS__
test_flags += -l:-fsanitize=address
endif

test/net/run: src/io/chafile.nim src/utils/opt.nim src/utils/twtstr.nim

test/net/run: test/net/run.nim
	$(NIMC) $(test_flags) --nimcache:"$(OBJDIR)/test_net" test/net/run.nim

.PHONY: map
map:
	$(NIM) $(FLAGS) r res/createmap.nim > src/encoding/charset_map.nim

.PHONY: test_js
test_js:
	(cd test/js && ./run.sh)

.PHONY: test_layout
test_layout:
	(cd test/layout && ./run.sh)

.PHONY: test_dhtml
test_dhtml:
	(cd test/dhtml && ./run.sh)

.PHONY: test_md
test_md:
	(cd test/md && ./run.sh)

.PHONY: test_net
test_net: test/net/run
	(cd test/net && ./run.sh)

.PHONY: test_pager
test_pager: test/pager/run.sh
	(cd test/pager && ./run.sh)

$(OBJDIR)/chagashi_test:
	mkdir -p $(OBJDIR)/chagashi_test
	cp test/charset/data.tar.xz $(OBJDIR)/chagashi_test
	unxz $(OBJDIR)/chagashi_test/data.tar.xz
	tar xf $(OBJDIR)/chagashi_test/data.tar -C $(OBJDIR)/chagashi_test

test/charset/%: test/charset/%.nim
	$(NIMC) $(test_flags) --nimcache:"$(OBJDIR)/test_$(notdir $@)" -o:$@ $<

test/charset/basic: src/encoding/charset.nim src/encoding/decoder.nim \
	src/encoding/decodercore.nim src/encoding/encoder.nim \
	src/encoding/charset.nim src/utils/cowstr.nim
test/charset/data: src/encoding/decoder.nim src/encoding/encoder.nim \
	src/encoding/decodercore.nim src/encoding/encodercore.nim \
	src/encoding/charset.nim

.PHONY: test_charset
test_charset: test/charset/run.sh $(OBJDIR)/chagashi_test test/charset/basic test/charset/data
	(cd test/charset && ./run.sh)
	test/charset/basic
	CGS_TESTDIR=$(OBJDIR)/chagashi_test test/charset/data

test/nim/%: test/nim/%.nim
	$(NIMC) $(test_flags) --nimcache:"$(OBJDIR)/test_$(notdir $@)" -o:$@ $<

test/nim/tlibregexp:
	$(NIMC) $(libregexp_flags) $(test_flags) \
		--nimcache:"$(OBJDIR)/test_$(notdir $@)" -o:$@ $<

test/nim/tjsref test/nim/tjsbind test/nim/tcatom test/nim/tcookie:
	$(NIMC) $(quickjs_flags) $(test_flags) \
		--nimcache:"$(OBJDIR)/test_$(notdir $@)" -o:$@ $<

test_names = tcatom tjsref tjsbind tlibregexp tchahash tchaos tcookie tlcgi tcowstr ttabutil
test_bin += $(foreach name,$(test_names),test/nim/$(name))

test/nim/tcatom: test/nim/tcatom.nim src/html/catom.nim
test/nim/tjsref: test/nim/tjsref.nim src/js/jsref.nim src/js/jsbind.nim \
	src/js/jsutils.nim src/js/quickjs.nim
test/nim/tjsbind: test/nim/tjsbind.nim src/js/fromjs.nim src/js/jsbind.nim \
	src/js/jsnull.nim src/js/jspropenumlist.nim src/js/jsref.nim \
	src/js/jstypes.nim src/js/jsutils.nim src/js/quickjs.nim \
	src/js/tojs.nim $(twtstr) lib/quickjs/*
test/nim/tlibregexp: $(cowstr) src/js/libregexp.nim src/utils/lrewrap.nim src/utils/opt.nim
test/nim/tchahash: src/utils/chahash.nim
test/nim/tchaos: $(chaos)
test/nim/tcookie: test/nim/tcookie.nim src/config/cookie.nim $(chafile) \
	$(chaos) $(dynstream)
test/nim/tlcgi: $(lcgi)
test/nim/tcowstr: $(cowstr) src/js/dtoa.nim src/js/jstypes.nim src/js/quickjs.nim
test/nim/ttabutil: $(cowstr) src/utils/chahash.nim src/utils/tabutil.nim

.PHONY: test_nim
test_nim: $(test_bin)
	for f in $(test_names); do test/nim/$$f; done

# slow, for manual use only
.PHONY: test_oklab
test_oklab: test/nim/toklab
	test/nim/toklab

.PHONY: test
test: test_js test_layout test_dhtml test_net test_md test_pager test_charset \
	test_nim
