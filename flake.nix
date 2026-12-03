{
  description = "LanHEP.jl development environment";

  # LanHEP (lhep) is compiled from source on first use, so the shell needs a
  # C/Fortran toolchain (gcc + gnumake come with mkShell's stdenv) next to Julia.

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          packages = [
            pkgs.julia-bin
            pkgs.gfortran
            pkgs.gnumake
          ];
          # gfortran's wrapper also provides cc/gcc; keep the C and Fortran
          # compilers from the same GCC so libgfortran links consistently.
          shellHook = ''
            export PATH=${pkgs.gfortran}/bin:$PATH
          '';
        };
      });

      formatter = forAllSystems (pkgs: pkgs.nixfmt);
    };
}
