# OpenAI Codex CLI from upstream's own signed release package.
#
# nixpkgs lags upstream by weeks and Codex ships every few days; an old
# client can handle newer models worse, so this tracks the latest stable
# release instead. version.json is only ever written by ./update.sh, which
# refuses to record a hash until the tarball's sigstore signature verifies
# against openai/codex's release workflow for that exact tag. The pinned hash
# then guarantees every machine installs those same verified bytes.
#
# The package is installed verbatim (no patchelf, no strip): codex, rg, bwrap
# and the helper servers are static-pie, and the glibc-linked voice host runs
# through programs.nix-ld on NixOS and natively on WSL.
{
  lib,
  stdenvNoCC,
  fetchurl,
  installShellFiles,
  makeBinaryWrapper,
  bubblewrap,
}:

let
  pin = lib.importJSON ./version.json;
  system = stdenvNoCC.hostPlatform.system;
  targets = {
    x86_64-linux = "x86_64-unknown-linux-musl";
  };
  target = targets.${system} or (throw "codex: unsupported system ${system}");
in
stdenvNoCC.mkDerivation {
  pname = "codex";
  inherit (pin) version;

  src = fetchurl {
    url = "https://github.com/openai/codex/releases/download/rust-v${pin.version}/codex-package-${target}.tar.gz";
    hash = pin.hashes.${system};
  };

  nativeBuildInputs = [
    installShellFiles
    makeBinaryWrapper
  ];

  # Upstream's tarball has no top-level directory.
  sourceRoot = ".";

  # Keep upstream's signed bytes as they are.
  dontConfigure = true;
  dontBuild = true;
  dontFixup = true;

  installPhase = ''
    runHook preInstall

    # Codex finds codex-path/ and codex-resources/ relative to its real
    # executable path (codex-package.json), so keep the layout together and
    # expose the entrypoint through a wrapper that execs it in place.
    #
    # Codex sandboxes commands with the first `bwrap` on PATH and warns on
    # every start when there is none, falling back to its bundled copy. Put
    # nixpkgs' bubblewrap at the end of its PATH so it finds a maintained one
    # without adding bwrap to the user's PATH; a bwrap already on PATH wins.
    mkdir -p $out/libexec/codex
    cp -a bin codex-path codex-resources codex-package.json $out/libexec/codex/
    makeBinaryWrapper $out/libexec/codex/bin/codex $out/bin/codex \
      --suffix PATH : ${lib.makeBinPath [ bubblewrap ]}

    installShellCompletion --cmd codex \
      --bash <($out/bin/codex completion bash) \
      --fish <($out/bin/codex completion fish) \
      --zsh <($out/bin/codex completion zsh)

    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    [ "$($out/bin/codex --version)" = "codex-cli ${pin.version}" ]
    runHook postInstallCheck
  '';

  meta = {
    description = "OpenAI's coding agent CLI (upstream signed release binaries)";
    homepage = "https://github.com/openai/codex";
    license = lib.licenses.asl20;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = builtins.attrNames targets;
    mainProgram = "codex";
  };
}
