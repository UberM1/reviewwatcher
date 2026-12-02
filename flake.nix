{
  description = "reviewwatcher: GitLab review requests, Jira epics and Argo CD in the macOS menu bar";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs = {
    self,
    nixpkgs,
  }: let
    system = "aarch64-darwin";
    pkgs = nixpkgs.legacyPackages.${system};
    version = self.shortRev or self.dirtyShortRev or "dev";
  in {
    packages.${system} = rec {
      reviewwatcher = pkgs.callPackage ./nix/package.nix {
        inherit version;
        src = self;
      };
      default = reviewwatcher;
    };

    homeManagerModules = rec {
      reviewwatcher = import ./nix/hm-module.nix self;
      default = reviewwatcher;
    };

    formatter.${system} = pkgs.alejandra;
  };
}
