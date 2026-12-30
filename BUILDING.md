Building and running Gale
==========================

Gale uses the [Meson](http://mesonbuild.com) and
[Ninja](https://ninja-build.org) build systems. You will need these
and a number of other development libraries installed to build
Gale. See the Dependencies section below for a list of packages to
install.

Building, running, tests and documentation
------------------------------------------

To build Gale, run the following commands from the top-level
directory of the source code repository:

```
meson setup build
ninja -C build
```

Once built, Gale can be run directly from the build directory without
being installed:

```
./build/src/gale
```

Note that certain desktop integration (such as being listed in an
application menu) requires full installation to work correctly.

To run the unit tests, use the Meson `test` command:

```
meson test -C build
```

API documentation will be built if `valadoc` is installed.

Consult the Meson documentation for information about configuring the
build, installing, and so on.

Build profiles
--------------

Gale can be built using a number of different build profiles, which
determine things like the application id, the location of stored data,
the name of the application, icon and other visual elements.

These can be set at build configuration time using the Meson `setup`
and `configure` commands, using the standard `-Dprofile=…` option. See
the `profile` option in `meson.options` for the current list of
supported types.

Maintainers must use the `release` build profile when packaging Gale,
otherwise when run it will use branding and data locations intended
for development only.

Note that setting the profile does not alter such things as compiler
options, use the standard Meson `--buildtype` argument for that.

Consult the Meson documentation for more information about configuring
options.

Dependencies
------------

Building Gale requires the following major libraries and tools:

 * GTK 4 (4.18 or later)
 * libadwaita (1.8 or later)
 * WebKitGTK (the API 6.0 variant)
 * SQLite 3
 * Vala

See the `meson.build` file in the top-level directory for the complete
list of required dependencies and minimum versions.

Gale requires SQLite is built with both FTS3 and FTS5 support. Ensure
`--enable-fts5`, `-DSQLITE_ENABLE_FTS3` and
`-DSQLITE_ENABLE_FTS3_PARENTHESIS` are passed to the SQLite configure
script.

All required libraries and tools are available from major Linux
distribution's package repositories, in releases that ship GNOME 49
or later.

Installing dependencies on Fedora
---------------------------------

Install them by running this command:

```
sudo dnf install meson vala desktop-file-utils appstream \
    enchant2-devel folks-devel gcr-devel glib2-devel gmime30-devel \
    gnome-online-accounts-devel gsound-devel gtk4-devel \
    iso-codes-devel itstool json-glib-devel libadwaita-devel \
    libgee-devel libicu-devel libpeas-devel libsecret-devel \
    libsoup3-devel libspelling-devel libstemmer-devel \
    libunwind-devel libxml2-devel libytnef-devel sqlite-devel \
    webkitgtk6.0-devel
```

Meeting invitations also need `evolution-data-server-devel` and
`libical-glib-devel`. Without them, pass `-Dcalendar=disabled`.

Installing dependencies on Ubuntu/Debian
----------------------------------------

Install them by running this command:

```
sudo apt-get install meson build-essential valac \
    desktop-file-utils appstream iso-codes gettext itstool \
    libenchant-2-dev libfolks-dev libgck-2-dev libgcr-4-dev \
    libgee-0.8-dev libglib2.0-dev libgmime-3.0-dev libgoa-1.0-dev \
    libgsound-dev libgtk-4-dev libadwaita-1-dev libicu-dev \
    libjson-glib-dev libpeas-2-dev libsecret-1-dev libsoup-3.0-dev \
    libspelling-1-dev libsqlite3-dev libstemmer-dev libunwind-dev \
    libwebkitgtk-6.0-dev libxml2-dev libytnef0-dev
```

Meeting invitations also need `libecal2.0-dev`,
`libedataserver1.2-dev` and `libical-dev`.

Gmail sign-in
-------------

Gale signs in to Gmail with a Google OAuth client. A build has none
unless one is given at build time, so to use Gmail accounts with your
own build, create a client in your own Google Cloud project:

 1. In the [Google Cloud console](https://console.cloud.google.com/),
    create a project and enable the **Gmail API** for it.
 2. Under **Google Auth Platform**, configure the consent screen. For
    a Google Workspace domain choose the Internal audience. Otherwise
    choose External, leave it in Testing, and add your Gmail addresses
    as test users. Google then asks you to sign in again every 7 days.
 3. Under **Clients**, create an OAuth client of type **Desktop app**
    and download its JSON file.
 4. Save the file as `~/.config/gale/google-oauth-client.json`.

Then add a Gmail account in Gale. It opens your browser to sign in.

Distributors with a client of their own can compile it in instead:

```
meson setup build \
    -Dgoogle_oauth_client_id=XXXX.apps.googleusercontent.com \
    -Dgoogle_oauth_client_secret=GOCSPX-XXXX
```

See [docs/gmail-api-design.md](docs/gmail-api-design.md) for how
sign-in works, and
[docs/google-oauth-verification.md](docs/google-oauth-verification.md)
for getting such a client verified by Google.

Building a Flatpak
------------------

`io.github.dragosboca.Gale.json` builds a development Flatpak on the
GNOME 51 runtime. With `flatpak-builder` and the `org.gnome.Sdk//51`
and `org.gnome.Platform//51` runtimes from Flathub installed:

```
flatpak-builder --user --install --force-clean \
    _flatpak io.github.dragosboca.Gale.json
flatpak run io.github.dragosboca.Gale.Devel
```

This builds about a dozen dependencies first and runs the tests, so
the first build takes a while.

A Flatpak keeps its settings under `~/.var/app`. For Gmail sign-in
with your own client, save the JSON file as
`~/.var/app/io.github.dragosboca.Gale.Devel/config/gale/google-oauth-client.json`.

Testing the user interface
--------------------------

`test/ui/run.py` runs the built app on a private display against a
fake Gmail server with made-up mail, drives it with keys and clicks,
and saves screenshots. It needs `Xvfb`, `xdotool` and Python 3, and
touches nothing in your home directory:

```
test/ui/run.py --build build --out /tmp/shots --more-mail \
    size:1280x800 idle:20 click:500,200 idle:10 shot:main
```

Run it with `--help` for the full list of steps and options.

`test/live/run-live.sh` tests against real Gmail, by sending mail
between two accounts of your own. Read the script before using it.

Updating DarkReader plugin
--------------------------

We're using [DarkReader API](https://github.com/darkreader/darkreader) for dark mode.

To update it, download latest version from CDN and save as ui/darkreader.js

 - [unpkg](https://unpkg.com/darkreader/)
 - [jsDelivr](https://www.jsdelivr.com/package/npm/darkreader)


```sh
curl https://cdn.jsdelivr.net/npm/darkreader/darkreader.js --output ui/darkreader.js
```

---
Copyright © 2016 Software Freedom Conservancy Inc.
Copyright © 2018-2020 Michael Gratton <mike@vee.net>
Copyright © 2026 Gale contributors
