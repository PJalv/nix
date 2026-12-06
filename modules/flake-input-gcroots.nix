{
  config,
  inputs,
  lib,
  ...
}: let
  selectedNames = config.flakeInputGcRoots.inputs;
  selectedInputs = lib.filterAttrs (name: _: builtins.elem name selectedNames) inputs;

  # Only walk selected inputs (and their transitive inputs) so headless hosts do
  # not force-evaluate or pin desktop-only inputs (e.g. eacSetup, gaming-nixpkgs).
  closure = lib.genericClosure {
    startSet = lib.mapAttrsToList (_name: input: {
      key = input.outPath;
      inherit input;
    }) selectedInputs;
    operator = {input, ...}:
      lib.mapAttrsToList (_name: i: {
        key = i.outPath;
        input = i;
      }) (input.inputs or {});
  };
in {
  options.flakeInputGcRoots.inputs = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = ["nixpkgs" "home-manager" "nix-ai" "private"];
    description = "Top-level flake input names whose transitive closures are pinned as system GC roots.";
  };

  config = {
    # Referencing the input sources from the system closure makes every system
    # generation a GC root for them, so GC cannot delete inputs that are expensive
    # or private to refetch.
    system.extraDependencies = map (x: x.input.outPath) closure;
  };
}
