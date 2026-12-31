fastlane documentation
----

# Installation

Make sure you have the latest version of the Xcode command line tools installed:

```sh
xcode-select --install
```

For _fastlane_ installation instructions, see [Installing _fastlane_](https://docs.fastlane.tools/#installing-fastlane)

# Available Actions

### load_asc_api_key

```sh
[bundle exec] fastlane load_asc_api_key
```

Load ASC API Key information to use in subsequent lanes

----


## iOS

### ios certificates

```sh
[bundle exec] fastlane ios certificates
```

Get certificates

### ios renew_certificates

```sh
[bundle exec] fastlane ios renew_certificates
```

Create a new distribution certificate and App Store profile when the stored ones have expired

### ios fetch_and_increment_build_number

```sh
[bundle exec] fastlane ios fetch_and_increment_build_number
```

Bump build number based on most recent TestFlight build number

### ios build_release

```sh
[bundle exec] fastlane ios build_release
```

Build the iOS app for release

### ios upload_release

```sh
[bundle exec] fastlane ios upload_release
```

Upload to TestFlight / ASC

### ios build_upload_testflight

```sh
[bundle exec] fastlane ios build_upload_testflight
```

Build and upload to TestFlight

----


## Mac

### mac certificates

```sh
[bundle exec] fastlane mac certificates
```

Get the certificates and the profile of the Mac app

### mac renew_certificates

```sh
[bundle exec] fastlane mac renew_certificates
```

Create the Mac app's App Store profile and installer certificate when there are none or they have expired

### mac fetch_and_increment_build_number

```sh
[bundle exec] fastlane mac fetch_and_increment_build_number
```

Bump build number based on the most recent TestFlight build of the Mac app

### mac build_release

```sh
[bundle exec] fastlane mac build_release
```

Build the Mac app for release

### mac upload_release

```sh
[bundle exec] fastlane mac upload_release
```

Upload the Mac app to TestFlight / ASC

### mac build_upload_testflight

```sh
[bundle exec] fastlane mac build_upload_testflight
```

Build the Mac app and upload it to TestFlight

----

This README.md is auto-generated and will be re-generated every time [_fastlane_](https://fastlane.tools) is run.

More information about _fastlane_ can be found on [fastlane.tools](https://fastlane.tools).

The documentation of _fastlane_ can be found on [docs.fastlane.tools](https://docs.fastlane.tools).
