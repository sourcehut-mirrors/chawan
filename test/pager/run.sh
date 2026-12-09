#!/bin/sh
if test -z "$CHA"
then	test -f ../../cha && CHA=../../cha || CHA=cha
fi

diff_cha() {
	$CHA "$@" || echo "exit code 1"
}

sed -E -e 's/^#([^ ])/\1/;s/^(history = ).*/\1false/' ../../bonus/config.toml >tmp_config.toml
if ! diff_cha -Ctmp_config.toml /dev/null | diff /dev/null -
then	rm tmp_config.toml
	exit 1
fi
rm tmp_config.toml

$CHA -Ctest.toml test.test >/dev/null || exit 1

if ! diff_cha -Ctest.toml -e 'cmd.custom.b()' 2>&1|diff test3.expected -
then	echo "Custom command test failed"
	exit 1
fi

if ! diff_cha -Ctest.toml test2.test2 | diff test2.expected -
then	exit 1
fi

if ! $CHA -Cno-lf-at-eof.toml -V >/dev/null
then	exit 1
fi

if $CHA -Cnul-at-eof.toml -V >/dev/null 2>/dev/null
then	echo "NUL was accepted at EOF"
	exit 1
fi

if ! $CHA -Cbad-siteconf.toml about:blank 2>&1 | grep -q 'missing match regex'
then	echo "bad siteconf accepted"
	exit 1
fi

if ! $CHA charset.html -Cconfig.toml -Iutf8 | diff charset.expected -
then	echo "charset override doesn't work for files"
	exit 1
fi

if ! $CHA charset.html -Cconfig.toml -o encoding.document-charset=utf8 | diff charset-fail.expected -
then	echo "document charset doesn't work for files"
	exit 1
fi

if ! $CHA <charset.html -Cconfig.toml -Iutf8 -Ttext/html | diff charset.expected -
then	echo "charset override doesn't work for stdin"
	exit 1
fi

if ! $CHA -Ctest.toml 'cgi-test://user:pass@test/' | diff cgi-test.expected -
then	echo "wrong CGI variables"
	exit 1
fi

if ! $CHA -obuffer.styling=false -Ctest.toml no-style.html | diff no-style.expected -
then	echo "styling=false"
	exit 1
fi

$CHA -Cconfig.toml -e 'quit()'
