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

## Rules

- Never commit the keystore, `key.properties`, or the password.
- Keep at least two offline copies of the keystore and the password.
- `flutter build apk --debug`, and any CI build without `key.properties`, is
  test-signed and cannot update a release install.
