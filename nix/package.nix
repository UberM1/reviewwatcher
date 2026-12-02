{
  lib,
  stdenvNoCC,
  librsvg,
  src,
  version ? "dev",
}:
# SwiftUI needs Apple's own Swift toolchain and SDK, which nixpkgs does not ship, so this
# builds with the Command Line Tools in /usr/bin (swiftc, iconutil, codesign). That reaches
# outside the store: it needs `sandbox = false` (the macOS default) or `sandbox = relaxed`.
stdenvNoCC.mkDerivation {
  pname = "reviewwatcher";
  inherit version;

  src = lib.cleanSourceWith {
    inherit src;
    filter = path: _type: let
      name = baseNameOf path;
    in
      name != "build" && name != "result" && name != "nix" && name != "flake.lock";
  };

  __noChroot = true;
  nativeBuildInputs = [librsvg];

  buildPhase = ''
    runHook preBuild
    # stdenv points these at nixpkgs' SDK; Apple's swiftc must find its own.
    unset SDKROOT DEVELOPER_DIR MACOSX_DEPLOYMENT_TARGET NIX_CFLAGS_COMPILE NIX_LDFLAGS
    export HOME="$TMPDIR"
    export PATH="$PATH:/usr/bin"
    VERSION=${lib.escapeShellArg version} bash ./build.sh
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/Applications"
    cp -R build/ReviewWatcher.app "$out/Applications/"
    runHook postInstall
  '';

  # Stripping or patching the binary would break the ad-hoc signature build.sh applied.
  dontFixup = true;

  meta = {
    description = "GitLab review requests, Jira epics and Argo CD in the macOS menu bar";
    homepage = "https://github.com/UberM1/reviewwatcher";
    platforms = ["aarch64-darwin"];
    mainProgram = "ReviewWatcher";
  };
}
