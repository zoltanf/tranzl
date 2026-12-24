# Installed application validation

The last public release is 0.2.3 for Apple Silicon. Keep RC2 and RC3 out of Linux distribution. Use an isolated account or a disposable VM for installation tests. Do not run these checks against a normal Tranzl profile.

## What failed in RC3

[RC3 archive checks](https://github.com/zoltanf/tranzl/actions/runs/50745325890) verified the desktop commands and launched the extracted apps. The user who extracted the files owned the application directory. [Installing through a package manager](https://github.com/zoltanf/tranzl/actions/runs/50747923744) changed the owner to root. Both Debian and Arch archives preserved mode 0700 on `/opt/Tranzl`, blocking desktop users. Both Ubuntu runners reproduced the permission error. Arch’s root-only checks missed it.

RC4 sets the application directory to 0755 before packaging. The archive test checks its mode, and the installed tests use an unprivileged user. The upgrade fixture on Ubuntu temporarily changes only RC3’s directory mode to seed test data, then restores 0700 before upgrading.

Arch also ranked `0.3.0_rc.3-1` above `0.3.0-1`. RC4 uses `0.3.0rc4-1`. A tester moving directly from the older draft may see a downgrade warning. The release gate is that the stable package sorts after the corrected candidates.

## RC4 results

Commit [a8cfc46](https://github.com/zoltanf/tranzl/commit/a8cfc46cd7653b165aa7f634d2c0da1608048fe0) passed [four installed-package jobs](https://github.com/zoltanf/tranzl/actions/runs/50748557639) and [six native jobs](https://github.com/zoltanf/tranzl/actions/runs/50748557572). The installed jobs built RC4 from source without publishing it. The RC3 baseline came from the original release workflow. The new directory-mode assertion also rejected the original x64 Debian and Arch archives on local inspection.

| Environment | Evidence | Still open |
| --- | --- | --- |
| [Arch x64 container](https://github.com/zoltanf/tranzl/actions/runs/50748557639/job/156599913566) | Clean pacman install, non-root executable access, shared libraries, icon, desktop entry, command link, removal, replacement of RC3, and stable version ordering passed. Pacman reported a downgrade for the old draft as expected. | Graphical upgrade and Arch ARM64 |
| [Arch x64 VM with Sway 1.12](https://github.com/zoltanf/tranzl/actions/runs/50809904449/job/156805058109) | The RC4 package and mounted AppImage both opened focused native Wayland windows with app ID `tranzl`. The installed package read a PNG from the clipboard, restored encrypted data with an explicit libsecret switch and translated offline. The AppImage released its FUSE mount after closing. | [Automatic keyring selection failed in RC4](https://github.com/zoltanf/tranzl/actions/runs/51173016495/job/158047541154). See the development checks below. |
| [Ubuntu 24.04 x64](https://github.com/zoltanf/tranzl/actions/runs/50748557639/job/156599913604) and [ARM64](https://github.com/zoltanf/tranzl/actions/runs/50748557639/job/156599913753) | Fresh install, desktop entry and icon, AppArmor file and syntax, sandbox helper mode, Xvfb launch, purge, upgrade, GNOME Keyring and real CPU translation passed. The workflow checks the loaded profile when the kernel reports AppArmor enabled. | Interactive desktop, actual keyring locking, mounted AppImage |
| [Ubuntu 26.04.1 x64](https://github.com/zoltanf/tranzl/actions/runs/51173359650/job/158048715959) and [ARM64](https://github.com/zoltanf/tranzl/actions/runs/51173359650/job/158048715910) | Original RC4 Debian packages built on 24.04 passed fresh installation, Xvfb launch, RC3 upgrade, automatic storage selection with `XDG_CURRENT_DESKTOP=ubuntu:GNOME`, protected data recovery, CPU translation and purge. | Interactive GNOME session, actual keyring locking, mounted AppImage |
| [Windows Server 2025 x64](https://github.com/zoltanf/tranzl/actions/runs/50748557639/job/156599913170) | Per-user NSIS install of RC3 in a path with spaces, Start menu shortcut, upgrade to RC4, Windows-protected data, real CPU translation, and uninstall passed. | Windows 11 standard user, clean RC4 install and interactive installer |

The Windows and Ubuntu jobs downloaded the pinned model through RC3 and used it for two translations after upgrading. On each restart the app restored a synthetic chat draft, input history and dark theme from the same isolated profile. On Ubuntu an intervening launch forced Chromium’s basic storage backend. Both sensitive stores refused writes, their encrypted bytes stayed unchanged, and the next keyring-backed launch recovered both entries. The test only checks files in the disposable profile after removal. It does not establish retention of the normal OS profile, wholly offline operation, or behavior on machines without developer tools.

## Reproducing automated checks

The [installed workflow](../.github/workflows/installed.yml) runs on disposable GitHub-hosted machines. It uses read-only access to the original RC3 build from run `50745325890`. Ubuntu 26.04 also downloads RC4 from run `50749757077` to check the original Debian packages built on Ubuntu 24.04. Other jobs build a candidate from the checkout. The workflow verifies each downloaded installer against its [draft digest](../tests/installed/SHA256SUMS.txt). Once the artifacts expire, update the run IDs and digests together or restore the verified files in a dedicated test environment.

Use the workflow's inference option or include `[installed-model]` in a triggering commit message to download the model through the baseline app and exercise a real translation after the upgrade. This uses about 4.6 GB of model downloads per Windows or Ubuntu job. The Arch job uses pacman inside an isolated container. It checks package metadata, file access, dependencies, desktop entries, icons and uninstall behavior. It has no graphical session.

### Arch x64 Wayland development checks

The [development build from 928d34b](https://github.com/zoltanf/tranzl/actions/runs/51174020186) passed on [Hyprland 0.57.2](https://github.com/zoltanf/tranzl/actions/runs/51174020186/job/158054592179) and [Sway 1.12](https://github.com/zoltanf/tranzl/actions/runs/51174020186/job/158054592447). Both the installed app and the mounted AppImage opened focused native Wayland windows with the expected identity. The installed app passed the clipboard, automatic keyring, write-refusal, offline media, cancellation and translation checks described below. The package SHA-256 begins with `a6c581dd44b54fcd`. The [build log](https://github.com/zoltanf/tranzl/actions/runs/51174020186/job/158050980139) records both full checksums.

Hyprland used a virtual display with software rendering and an empty configuration. Omarchy's own launcher, shortcuts, fractional scaling, physical GPU and a real keyring lock prompt still need interactive testing.

The [original RC4 test](https://github.com/zoltanf/tranzl/actions/runs/50809904449) used checksum-verified packages from [build 50749757077](https://github.com/zoltanf/tranzl/actions/runs/50749757077). That test selected GNOME Keyring explicitly. With the override removed on Sway, the same binary reported temporary storage even with an unlocked keyring. Development builds request libsecret when the primary desktop is Sway or Hyprland and the user has not selected a password store. RC4 remains unchanged.

The [Arch desktop workflow](../.github/workflows/arch-desktop.yml) builds and verifies the current x64 packages once, then tests those files in separate 12 GiB Arch VMs. The CI artifact and its checksums identify the exact build. Its package version can match an earlier draft even when the code has changed. Only the test files and packages enter the VM on a read-only CD.

A regular user launches the desktop entry without Electron arguments. A separate launch reads a 512 × 512 test PNG through the clipboard API and saves synthetic data using the app's default keyring selection. The second session has only loopback networking. It checks refusal to write with the basic backend and with an unreachable session bus, then reopens the encrypted files with GNOME Keyring. The last session launches the AppImage after pacman removal and checks its window identity and FUSE cleanup.

Enable `inference` or include `[installed-model]` in a triggering commit to acquire the model and media projector through the first session. This uses about 5.2 GB per VM. After restarting offline, the test asks the app to identify a different image, transcribe the public-domain speech fixture, stop an active generation and translate “Good morning” to German.

### Windows desktop development checks

The [Windows workflow](../.github/workflows/windows-desktop.yml) builds x64 binaries on Windows Server 2025. It checks the executable architecture and each of the seven Tranzl icon sizes in both the NSIS installer and the ZIP. Both test hosts receive those same checksum-verified files. GitHub's Windows 11 runner uses ARM64 hardware and Windows x64 emulation. The project still distributes only x64 Windows builds.

The [first standard-user run](https://github.com/zoltanf/tranzl/actions/runs/51664755252) passed on Windows 11 Enterprise build 26200 and Windows Server 2025 build 26100. Each job creates a disposable local account outside the Administrators group. The tests use silent per-user installation to a path containing spaces and `ü`. They check the Start menu and desktop link targets and AppUserModelIDs, launch the Start menu shortcut, and recover a window saved on a disconnected display. A synthetic image checks the Windows clipboard API. Renderer key events exercise Ctrl+V with Unicode text and Ctrl+Enter with empty input. The ZIP reads the same isolated encrypted data after uninstall.

For upgrade testing the job installs the checksum-verified RC3 baseline, creates a separate synthetic profile, and installs the candidate over it. The original draft and development builds can share the same version string. Keep the candidate's workflow run and SHA-256 file with the test result.

The [Windows 11](https://github.com/zoltanf/tranzl/actions/runs/51666024306/job/159708583037) and [Windows Server](https://github.com/zoltanf/tranzl/actions/runs/51666024306/job/159708582800) offline tests passed with the [309c59f build](https://github.com/zoltanf/tranzl/actions/runs/51666024306/job/159706625215). Enable `inference` or include `[installed-model]` in a triggering commit to repeat the test. The baseline downloads the pinned runtime and model. After upgrading, the host blocks outbound internet access for the test account and starts a fresh process. An external HTTPS check succeeds before the block and fails afterward. With loopback still available, the app restores the protected draft, input history and theme and translates “Good morning” to “Guten Morgen” on CPU. The host removes its temporary rule and account on completion.

The remaining Windows checks are native Windows 11 x64 hardware, the interactive installer, SmartScreen behavior and visual taskbar grouping across real displays. The automated test verifies retention in an isolated profile outside the installation directory. It does not exercise a user's normal profile.

## Remaining desktop checks

Use a fresh test account on Omarchy, Ubuntu Desktop and Windows 11. Record the OS, architecture, desktop session, app version and installer checksum with each result. Use synthetic text and files only.

1. Verify the installer against the matching checksum file. Install with the platform package manager or per-user installer. Launch from the desktop application menu as a regular user. Check the icon, window association and keyboard shortcuts.
2. On Omarchy, check the Hyprland application launcher, window focus, scaling and clipboard image paste. On Ubuntu, leave the default AppArmor policy enabled. For AppImage, test a real FUSE mount on a supported host. Never disable Chromium’s sandbox.
3. Save a draft and an input-history entry. Change the theme, restart and verify the data. On Linux, repeat with an unavailable keyring, then unlock it and confirm the original entries return.
4. Acquire the model and media projector once. Disconnect the network and test text translation, an image, audio, cancellation and another translation. Reconnect for the next install.
5. Upgrade in place, reopen from the same shortcut, and confirm the theme, chats, history and downloaded model survive. Remove the app and confirm that launchers disappear and saved data remains.
