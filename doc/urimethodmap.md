<!-- CHA-URIMETHODMAP 5 -->

# URI method map support in Chawan

*urimethodmap* is a deprecated format to map unrecognized protocols to
known protocols.  It is not recommended to use it in Chawan anymore,
instead the (strictly more expressive) *browsecap* format should be used.
See [**cha-mailcap**](mailcap.md)(5) for details on that format.

## Migrating to browsecap

Translating existing urimethodmap entries is done using the `cgioutput`
field for CGI entries, and the `uri` field for non-CGI entries.
For example, following urimethodmap file:

```
scheme1: /cgi-bin/blah.cgi?%s
scheme2: https://example.org/?%s
scheme3: /cgi-bin/scheme3.cgi
```

would map to the following entries in ~/.chawan/browsecap (or
~/.config/chawan/browsecap):

```
# If the script takes the URI as QUERY_STRING, use `%u'.
scheme1; /cgi-bin/blah.cgi?%u; cgioutput
# If you're transparently mapping to another scheme, use `uri' with `resource'.
scheme2; https://example.org/?%u; uri; resource
# browsecap does not set `MAPPED_URI_...' variables.  Instead, you can
# either update the script to pass templates as arguments, or set the
# environment variables yourself:
scheme3; MAPPED_URI_HOST=%h \
	MAPPED_URI_PORT=%p \
	MAPPED_URI_PATH=%s \
	/cgi-bin/scheme3.cgi; cgioutput
```

The only non-trivial part is auth data.  In urimethodmap, this is exposed
as `$MAPPED_URI_USERNAME` and `$MAPPED_URI_PASSWORD`, but in browsecap,
only `$REMOTE_USER` is available; the password must be parsed out
of the `$HTTP_AUTHORIZATION` environment variable (also available as
`Authorization` in `$REQUEST_HEADERS`).  The rationale is to allow for
better support of various authorization methods in the future.

If your script only needs the username, the `$REMOTE_USER` environment
variable can be used.

## See also

[**cha**](cha.md)(1) [**cha-mailcap**](mailcap.md)(5) [**cha-cgi**](cgi.md)(5)
