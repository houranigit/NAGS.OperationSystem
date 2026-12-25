# Google Play Internal Testing

The [Android workflow](../../../.github/workflows/android-internal.yml) runs after tests on a push to `main` when the [app module](../../../src/Host/OperationsSystem.Mobile/app/build.gradle.kts) has a higher `versionCode` than the last successful `main` CI push. A failed release can therefore retry on the next push without a new code. With no successful run, the comparison uses the previous commit from the push event. Update `versionName` with the code. The workflow tests the app and signs the bundle with the existing upload key. The separate publisher checks Google Play for used codes, checks the upload digest and commits only to `internal` for `com.nags.operations`. A repeated active code changes nothing.

## Configure once

1. Protect `main` and review workflow, Gradle and publishing changes before merging. In GitHub, create the **play-internal** environment and restrict deployments to the branch `main`. No reviewer is needed for internal distribution.
2. In [Google Cloud Shell](https://shell.cloud.google.com/), upload the reviewed [setup-google.sh](setup-google.sh) file. Run `bash setup-google.sh PROJECT_ID` with the approved project ID. The script explicitly enables IAM, Cloud Resource Manager, IAM Service Account Credentials, Security Token Service and Google Play Android Developer APIs. It creates a dedicated [GitHub OIDC provider and pool](https://cloud.google.com/iam/docs/workload-identity-federation-with-deployment-pipelines) and the `nags-play-internal` service account. It binds only `roles/iam.workloadIdentityUser` on that account. The provider restricts access to this owner and repository by ID, the `main` branch, the `play-internal` environment and the Android workflow. Existing identities stop setup. Inspect any partial setup in IAM before proceeding. Record the two non-secret output values for step 4.
3. In Play Console, configure the existing app's Internal testing track and testers. [Invite the service account](https://developers.google.com/android-publisher/getting_started) printed in step 2 with app-level read access and **Release apps to testing tracks** only for this app. Keep production release permissions with the human approver.
4. In **play-internal**, set the following values. Keep signing material out of Git and logs.

   | Kind | Name | Value |
   |---|---|---|
   | Variable | `GOOGLE_WORKLOAD_IDENTITY_PROVIDER` | Full provider resource name including numeric project number |
   | Variable | `GOOGLE_PLAY_SERVICE_ACCOUNT` | Service account email |
   | Secret | `ANDROID_GOOGLE_SERVICES_JSON_BASE64` | Single-line Base64 of the Android Firebase client `google-services.json` |
   | Secret | `ANDROID_SIGNING_STORE_BASE64` | Single-line Base64 of the existing Play upload keystore |
   | Secret | `ANDROID_SIGNING_STORE_PASSWORD` | Keystore password |
   | Secret | `ANDROID_SIGNING_KEY_ALIAS` | Upload key alias |
   | Secret | `ANDROID_SIGNING_KEY_PASSWORD` | Upload key password |
   | Secret | `ANDROID_ARTIFACT_PASSWORD` | Separate, randomly generated single-line secret of at least 32 random bytes encoded as Base64. Encrypts the one-day bundle handoff between jobs in the public repository. |

5. Set the **repository variable** `ANDROID_INTERNAL_ENABLED` to `true` last. Remove it to stop future submissions. The Android job uses short-lived Google credentials. Keep Firebase Admin and Google service-account keys out of this configuration.

## First release and recovery

Use the [component version command](../../../docs/architecture/production-runbook.md#component-versions) for mobile changes. It increments both the four-part display version and the separate Android `versionCode`. Promoting an existing tested bundle to production keeps both identifiers.

Select **Actions → Android internal testing → Run workflow → main** to test signing and Google Play access. The default manual run reads the track and bundle lists, then discards its temporary edit without uploading. To submit the current version or retry a failed upload after CI passes, tick **Submit this version to Internal Testing after checks**. Check the Play Console track first if a prior commit timed out. Resolve unfinished drafts manually. If a code was uploaded outside a track, inspect it in Play Console before choosing a higher code.

Check the [mobile upgrade precautions](../../../src/Host/OperationsSystem.Mobile/README.md#updating-to-2019-with-offline-work) with a tester. Verify sign-in, offline work orders, attachments and the API before manually promoting the tested release to production in Play Console. Google review and publication timing still apply.
