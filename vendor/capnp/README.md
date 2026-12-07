# Cap’n Proto runtime

The kj and capnp runtime libraries from [Cap’n Proto](https://capnproto.org) 1.5.0
(tag `v1.5.0`, commit `373e61ec89e2359f1c362e9b2eadc552f4779306`), MIT licensed
(`vendor/LICENSE`).

Only the “lite” sources are compiled (`CAPNP_LITE=1`, set for all targets in the
top-level `default.rave`): that is all `plist` and `encoding` need, i.e. building
and reading (packed) messages. `vendor/src` contains the `.c++` files listed in
`default.rave` plus the public headers of `kj` and `capnp`.

The `.capnp` schemas are still compiled with the `capnp` tool from Homebrew, and
the generated code refuses to compile against a runtime of a different version.
When Homebrew’s `capnp` is upgraded, update this copy to the same version:

	git clone --depth 1 --branch vX.Y.Z https://github.com/capnproto/capnproto.git
	# copy the files listed in default.rave, c++/src/{kj,kj/parse,kj/std,capnp}/*.h,
	# c++/src/capnp/*.capnp and LICENSE over vendor/
