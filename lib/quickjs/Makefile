CFLAGS = -fwrapv -O3 -Wall -g -flto -ffat-lto-objects

CFLAGS += -DCONFIG_VERSION=\"$(shell cat VERSION)\" -DCONFIG_NO_ATOMICS -MMD

all: libquickjs.a libregexp.a

QJS_OBJS = quickjs.o dtoa.o libregexp.o libunicode.o cutils.o

libquickjs.a: $(QJS_OBJS)
	$(AR) rcs $@ $^

libregexp.a: libregexp.o libunicode.o cutils.o
	$(AR) rcs $@ $^

.c.o:
	$(CC) $(CFLAGS) -c -o $@ $<

clean:
	rm -f $(QJS_OBJS)

distclean: clean
	rm -f libquickjs.a libregexp.a

-include *.d
