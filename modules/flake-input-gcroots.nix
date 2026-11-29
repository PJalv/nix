{
  inputs,
  lib,
  ...
}: let
  # Every flake input (and their transitive inputs), excluding this flake itself.
  closure = lib.genericClosure {
    startSet = lib.mapAttrsToList (_name: input: {
      key = input.outPath;
      inherit input;
    }) (removeAttrs inputs ["self"]);
    operator = {input, ...}:
      lib.mapAttrsToList (_name: i: {
        key = i.outPath;
        input = i;
      }) (input.inputs or {});
  };
in {
  # Referencing the input sources from the system closure makes every system
  # generation a GC root for them, so GC cannot delete inputs that are expensive
  # or private to refetch.
  system.extraDependencies = map (x: x.input.outPath) closure;
}
