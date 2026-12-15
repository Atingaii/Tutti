# Windows Store builds

The manual **Windows Store package** workflow produces one unsigned MSIX bundle with x64
and ARM64 packages for Windows 10 build 19041 or later. It never publishes to the Store,
changes a GitHub Release or runs the other platforms. Keep the existing NSIS installer for
direct downloads. Microsoft's Store signature applies to packages distributed by the Store.

## Validate before enrollment

Choose `validation` and the desktop version. For a pre-1.0 client such as `0.1.110`, the
test MSIX identity uses `1.1.110.0` while the executable keeps `0.1.110`. This mapping
only applies to validation. Each Windows runner
builds the native app, packs and extracts it with MakeAppx, compares the files and launches
the extracted executable to check the renderer, sign-in page and update policy. A final
runner bundles both architectures and compares the extracted packages with the originals.
It signs a disposable copy with a local test certificate and verifies its cryptographic
signature, then removes the key and copy without installing a trusted root.

The `validation` artifact uses a test identity. Keep it out of Releases and Partner Center.
These checks do not cover a Store installation, real account sign-in or Microsoft certification.

## Prepare a submission

The publisher must [register and verify their account](https://storedeveloper.microsoft.com/)
and reserve an MSIX app name. Copy the public fields from **Partner Center → Product
management → Product identity** into GitHub Actions repository variables.

| Repository variable          | Partner Center field                        |
| ---------------------------- | ------------------------------------------- |
| `TUTTI_STORE_IDENTITY`       | Package/Identity/Name                       |
| `TUTTI_STORE_PUBLISHER`      | Package/Identity/Publisher, including `CN=` |
| `TUTTI_STORE_PUBLISHER_NAME` | Package/Properties/PublisherDisplayName     |
| `TUTTI_STORE_DISPLAY_NAME`   | Reserved display name, defaults to `Tutti`  |

Choose `submission` with the release commit and an increasing X.Y.Z version. The last
component of X.Y.Z.0 is reserved for the Store. Download the combined unsigned
`Tutti-Windows-submission-X.Y.Z` artifact, extract the `.msixbundle` and upload it to
Partner Center. No private key or account password goes into the workflow.

Explain the restricted `runFullTrust` capability during submission. Tutti runs the native
Electron desktop client and launches user-selected local coding agents and terminal
processes to work with files in the user's projects. The Store owns updates and taskbar
identity for this build. Desktop registry-based startup is disabled in this package.

Review the listing, privacy policy and certification notes before submitting. Test the
certified package through a private Store audience on both architectures before rollout.
See Microsoft's [package requirements](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/msix/app-package-requirements).
