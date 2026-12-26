{
  lib,
  stdenv,
  mkMesonLibrary,

  unixtools,
  darwin,
  freebsd,

  nix-util,
  boost,
  curl,
  aws-c-common,
  aws-crt-cpp,
  libseccomp,
  nlohmann_json,
  sqlite,
  cmake, # for resolving aws-crt-cpp dep

  busybox-sandbox-shell ? null,
  pkgsStatic,

  # Configuration Options

  version,

  embeddedSandboxShell ? stdenv.hostPlatform.isStatic,

  withSandboxShell ? stdenv.hostPlatform.isLinux || stdenv.hostPlatform.isFreeBSD,
  sandboxShell ?
    if stdenv.hostPlatform.isLinux then
      "${busybox-sandbox-shell}/bin/busybox"
    else if stdenv.hostPlatform.isFreeBSD then
      "${pkgsStatic.bash}/bin/bash"
    else
      null,

  withAWS ?
    # Default is this way because there have been issues building this dependency
    (lib.meta.availableOn stdenv.hostPlatform aws-c-common) && !(stdenv.hostPlatform.isOHOS or false),

  # Only in nixpkgs with HarmonyOS support.
  ohos ? null,
}:

let
  isOHOS = stdenv.hostPlatform.isOHOS or false;
in


let
  inherit (lib) fileset;
in

mkMesonLibrary (finalAttrs: {
  pname = "nix-store";
  inherit version;

  workDir = ./.;
  fileset = fileset.unions [
    ../../nix-meson-build-support
    ./nix-meson-build-support
    ../../.version
    ./.version
    ./meson.build
    ./meson.options
    ./include/nix/store/meson.build
    ./linux/meson.build
    ./linux/include/nix/store/meson.build
    ./darwin/meson.build
    ./freebsd/meson.build
    ./unix/meson.build
    ./unix/include/nix/store/meson.build
    ./windows/meson.build
    (fileset.fileFilter (file: file.hasExt "cc") ./.)
    (fileset.fileFilter (file: file.hasExt "hh") ./.)
    (fileset.fileFilter (file: file.hasExt "sb") ./.)
    (fileset.fileFilter (file: file.hasExt "md") ./.)
    (fileset.fileFilter (file: file.hasExt "sql") ./.)
  ];

  nativeBuildInputs =
    lib.optional withAWS cmake ++ lib.optional embeddedSandboxShell unixtools.hexdump;

  buildInputs = [
    boost
    curl
    sqlite
  ]
  ++ lib.optional stdenv.hostPlatform.isLinux libseccomp
  ++ lib.optional stdenv.hostPlatform.isFreeBSD freebsd.libjail
  ++ lib.optional withAWS aws-crt-cpp;

  propagatedBuildInputs = [
    nix-util
    nlohmann_json
  ];

  # Don't use the default name "build": that conflicts with an existing directory.
  mesonBuildDir = "meson-build-dir";

  mesonFlags = [
    (lib.mesonEnable "seccomp-sandboxing" stdenv.hostPlatform.isLinux)
    (lib.mesonBool "embedded-sandbox-shell" embeddedSandboxShell)
    (lib.mesonEnable "s3-aws-auth" withAWS)
  ]
  ++ lib.optionals withSandboxShell [
    (lib.mesonOption "sandbox-shell" sandboxShell)
  ]
  # On HarmonyOS, Nix lives in the terminal app's private storage, the same
  # path on every device, and signs ELF files again after rewriting hashes in
  # them, since the system only runs files whose signature matches.
  ++ lib.optionals isOHOS [
    (lib.mesonOption "store-dir" "${ohos.nixPrefix}/store")
    (lib.mesonOption "localstatedir" "${ohos.nixPrefix}/var")
    (lib.mesonOption "log-dir" "${ohos.nixPrefix}/var/log/nix")
    (lib.mesonOption "sysconfdir" "${ohos.nixPrefix}/etc")
    (lib.mesonOption "ohos-sign-tool" "${ohos.binary-sign-tool}/bin/binary-sign-tool")
  ];

  meta = {
    platforms = lib.platforms.unix ++ lib.platforms.windows;
  };

})
