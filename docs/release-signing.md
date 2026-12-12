# Release signing

The release APK must be signed with one keystore for the life of the app. Android
refuses to install an update signed with a different key, so losing this key
means every installed copy has to be uninstalled first, taking its data with it.

## Key material

- Keystore: `electrician-release.jks`, PKCS12, RSA 4096, alias `electrician`,
  valid until 2056-12-04.
- Certificate SHA-256:
  `E8:88:8B:0C:95:C2:6D:32:C8:02:E8:9F:7D:D2:A8:AC:81:72:40:A6:38:EB:3E:8B:56:34:7A:D2:02:88:11:AF`
- The keystore file and its password are **not** in this repository. The
  password is stored in the user's vault entry "Electrician release keystore",
  and the file is kept with the user. Losing either one loses the signing
  identity.

## Signing a build

1. Put the keystore outside the repository, for example
   `~/keys/electrician-release.jks`.
2. Create `android/key.properties` (ignored by git):

   ```
   storeFile=/home/<you>/keys/electrician-release.jks
   storePassword=<keystore password>
   keyAlias=electrician
   keyPassword=<same password>
   ```

   `android/key.properties.example` shows the shape. Without this file the build
   falls back to the debug key, which is only for tests.
3. Build:

   ```
   flutter build apk --release
   ```

4. Verify the signature and that it matches the certificate above:

   ```
   apksigner verify --print-certs build/app/outputs/flutter-apk/app-release.apk
   ```

   The printed `SHA-256 digest` must equal the fingerprint listed here. If it
   does not, the build is signed with the wrong key and must not be shipped.

## Signing from GitHub Actions

`.github/workflows/build-apk.yml` signs the release APK on CI when two
repository secrets exist. Add them under Settings -> Secrets and variables ->
Actions -> New repository secret:

- `KEYSTORE_BASE64`: the keystore file itself, base64-encoded on one line:
  `base64 -w0 electrician-release.jks` (macOS:
  `base64 -i electrician-release.jks | tr -d '\n'`).
- `KEY_PASSWORD`: the keystore password. It is also the key password, because
  the PKCS12 keystore uses one password for both.

How the workflow uses them:

1. It decodes the keystore to `$RUNNER_TEMP/electrician-release.jks`, outside
   the checkout, and checks that alias `electrician` opens with `KEY_PASSWORD`.
   A secret that does not decode to a usable keystore fails the run with that
   message.
2. It writes `android/key.properties` for that one run, so Gradle signs with the
   release key.
3. It verifies the built APK with `apksigner` and fails the run unless the
   certificate SHA-256 matches the fingerprint above.
4. It uploads the APK as the artifact `electrician-release-signed-apk`.
5. It deletes `android/key.properties` and the decoded keystore in a final step
   that runs even after a failure.

If `KEYSTORE_BASE64` or `KEY_PASSWORD` is absent, the workflow skips the
keystore step, prints that it is doing so, builds a debug-signed APK for the
compatibility tests, and uploads it under the old artifact name
`electrician-compatibility-test-apk`. A missing secret never turns the run red.
A wrong password or a bad keystore does, because that build could not ship.

The keystore and the password never enter the repository and are never written
to the workflow log; GitHub also masks secret values in logs.

## Rules

- Never commit the keystore, `key.properties`, or the password.
- Keep at least two offline copies of the keystore and the password.
- `flutter build apk --debug`, and any CI build without the signing secrets, is
  test-signed and cannot update a release install.
- Do not print, echo, or `set -x` around the signing step on CI.
