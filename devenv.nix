{ pkgs, lib, config, inputs, ... }:

let rpkgs = with pkgs.rPackages; [ renv ];
in {
  packages = with pkgs; [
    (rWrapper.override { packages = rpkgs; })
    (radianWrapper.override { packages = rpkgs; })

    pandoc

    gcc
    gfortran
    pkg-config
    cmake
    gnumake

    curl
    openssl

    libpng
    libjpeg
    libtiff
    qpdf
    poppler

    harfbuzzFull
    fribidi
    freetype
    fontconfig
    cairo
    pango

    libxml2
    libxslt

    air-formatter
  ];

  # Set LD_LIBRARY_PATH so R packages can find shared libraries at runtime
  env.LD_LIBRARY_PATH = with pkgs; lib.makeLibraryPath [ openssl ];

  languages.julia = {
    enable = true;
    # 1.12.5, pinned by the nixpkgs-julia input in devenv.yaml
    package =
      inputs.nixpkgs-julia.legacyPackages.${pkgs.stdenv.system}.julia-bin;
  };

  # Set up environment variables
  env = {
    JULIA_PROJECT = ".";
    # Search in active project environment (@), then standard
    # libraries (for things like Pkg, LinearAlgebra)
    # Note that this means you need Revise and OhMyREPL in your project Manifest
    JULIA_LOAD_PATH = "@:@stdlib";
    # Fonts for the R plots: Roboto, which the paper's fish figures are set
    # in, on top of the host's own fonts. Without this a host that lacks
    # Roboto silently draws them in another font.
    FONTCONFIG_FILE = "${pkgs.makeFontsConf {
      fontDirectories = [ pkgs.roboto ];
      includes = [ "/etc/fonts/fonts.conf" ];
    }}";
  };

  enterShell = ''
    alias r='radian'
    alias R='radian'
    echo "Julia/R development environment activated"
  '';
}
