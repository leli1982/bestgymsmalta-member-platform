# CP laptop — installed dependency evidence (18 December 2026)

User reported Administrator PowerShell read-only results on CP laptop. No reader attached; no SDK loaded, no fingerprint processing, no driver install, no attendance operation. Working V11.1 and R2 remain unchanged.

| Archived SDK component | Installed SHA-256 | Authenticode status |
|---|---|---|
| SecuGen.FDxSDKPro.Windows.dll | 8b0b4874096e45ddab04e51f89b47a00ba8541ce61bd910e8f41e04cc9fff172 | NotSigned |
| sgfpamx.dll | 5536fe0b0b3ccaf53733d9a2f5409cd5868a5a5daaf03b8c00862df4f2926115 | NotSigned |
| sgfplib.dll | 8f06d5a827facd202e8140ed9fbe892ba6816a8507f17055a7c83be21f403cfa | NotSigned |
| sgwsqlib.dll | 25695e7e71cd1b013338f4fbbe7bb51d8887a323977b68ef259bbea48289db7f | NotSigned |

All match the exact archived V11 SDK hashes. No signature claim is made for those DLLs; hash equality is not independent proof of vendor provenance.

Windows PnPUtil reported published name oem34.inf, original sgfduwumdfamd64.inf, provider SecuGen Corporation, biometric device class {53d29ef7-377c-4d14-864b-eb3a85769359}, version 1.0.0.2 (04/08/2026), signer Microsoft Windows Hardware Compatibility Publisher. This matches the archived driver package identity and version. This is driver-store inventory, not evidence that a reader is currently connected or a physical capture works. Do not reinstall the matching driver on CP or repeat earlier handoff tests.

The V11 machine-dependency installation already skips a compatible driver and runtime when present; preserve that behavior in the eventual unified installer while retaining package hash and trust checks. The SDK binaries themselves remain unsigned, and release installer signing and provenance verification have not been completed. No changes were made to TEST or LIVE. Secure physical API integration, actual hardware acceptance, clean new-machine installation/uninstallation and release approval still outstanding. Prior blocked encrypted transaction proof remains blocked.