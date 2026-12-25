# MailCore2 source package

This is the local Swift package used by the Xcode project. The app builds from a regular checkout or source ZIP, including offline. It needs no package registry, setup script, Git submodules or precompiled third-party frameworks.

[MailCore2](https://github.com/MailCore/mailcore2/tree/95e1f698e0c9f5e4619640d74245775af1ae3f49) pins ctemplate, libetpan, json-c and Tidy in its Git tree. The snapshot keeps the Apple build inputs and upstream licenses. It omits sample applications, other platform projects and unrelated dependencies. The only change to compiled code is in MCSMTPSession.cpp. Apple's package does not compile Cyrus SASL. For password submission after TLS verification we use the built-in libetpan PLAIN and LOGIN methods.

## Reproduce the snapshot

Maintainers can run the following from the root of the iOS repository.

```sh
work=$(mktemp -d)
git init "$work/source"
git -C "$work/source" remote add origin https://github.com/MailCore/mailcore2.git
git -C "$work/source" fetch --no-tags --depth=1 origin 95e1f698e0c9f5e4619640d74245775af1ae3f49
git -C "$work/source" checkout --detach FETCH_HEAD
git -C "$work/source" submodule update --init --depth 1 deps/ctemplate deps/tidy-html5 deps/libetpan
git -C "$work/source/deps/libetpan" submodule update --init --depth 1 dependencies/submodules/json-c
python3 Scripts/vendor.py "$work/source" "$work/MailCore2"
diff -qr Vendor/MailCore2 "$work/MailCore2"
```

Keep the revision and the notices in sync when upgrading. Run the loopback transport tests after any dependency change.
