# Jacob10383's Kalico printer configs, one directory per K2 model:
#   k2-base  base K2 (best guess, from the k2-base-combo branch)
#   k2       K2 Plus
#   k2-pro   K2 Pro
# They seed the mutable config directory on first start.
{
  lib,
  fetchFromGitHub,
  runCommand,
}:
let
  src = fetchFromGitHub {
    owner = "Jacob10383";
    repo = "kalico";
    rev = "3f30133afce41d6a3f47af4a41db6fd4ae6ac442";
    hash = "sha256-HlAE7ojnBkSNGsF9fdAJcgY2EqpMjop6KuOrJ6ZMzjU=";
  };
in
runCommand "kalico-k2-config-0-unstable-2026-12-09" { inherit src; } ''
  mkdir -p $out
  for model in k2-base k2 k2-pro; do
    cp -r $src/config/$model $out/$model
  done
''
