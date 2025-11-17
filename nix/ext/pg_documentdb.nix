{
  lib,
  stdenv,
  fetchFromGitHub,
  postgresql,
  buildEnv,
  pkg-config,
  libbson,
  mongo-c-driver,
}:

let
  pname = "pg_documentdb";

  # Load version configuration from external file
  allVersions = (builtins.fromJSON (builtins.readFile ./versions.json)).${pname};

  # Filter versions compatible with current PostgreSQL version
  supportedVersions = lib.filterAttrs (
    _: value: builtins.elem (lib.versions.major postgresql.version) value.postgresql
  ) allVersions;

  # Derived version information
  versions = lib.naturalSort (lib.attrNames supportedVersions);
  latestVersion = lib.last versions;
  numberOfVersions = builtins.length versions;
  packages = builtins.attrValues (
    lib.mapAttrs (name: value: build name value.hash value.revision) supportedVersions
  );

  # Build function for individual versions
  build =
    version: hash: revision:
    stdenv.mkDerivation rec {
      inherit pname version;

      buildInputs = [
        postgresql
        libbson
        mongo-c-driver
      ];

      nativeBuildInputs = [
        pkg-config
      ];

      src = fetchFromGitHub {
        owner = "documentdb";
        repo = "documentdb";
        rev = "refs/tags/${revision}";
        inherit hash;
      };

      # DocumentDB uses standard PostgreSQL extension build system
      makeFlags = [ "USE_PGXS=1" ];

      # Build both pg_documentdb_core and pg_documentdb
      preBuild = ''
        # Set up the build environment
        export PG_CONFIG=${postgresql}/bin/pg_config
      '';

      installPhase = ''
        mkdir -p $out/{lib,share/postgresql/extension}

        # Install pg_documentdb_core first (extension name: documentdb_core)
        cd pg_documentdb_core
        make install USE_PGXS=1 DESTDIR=$out prefix=""
        cd ..

        # Install pg_documentdb (extension name: documentdb)
        cd pg_documentdb
        make install USE_PGXS=1 DESTDIR=$out prefix=""
        cd ..

        # Create version-specific shared libraries
        if [ -f $out/lib/pg_documentdb_core${postgresql.dlSuffix} ]; then
          mv $out/lib/pg_documentdb_core${postgresql.dlSuffix} \
             $out/lib/pg_documentdb_core-${version}${postgresql.dlSuffix}
        fi

        if [ -f $out/lib/pg_documentdb${postgresql.dlSuffix} ]; then
          mv $out/lib/pg_documentdb${postgresql.dlSuffix} \
             $out/lib/pg_documentdb-${version}${postgresql.dlSuffix}
        fi

        # Create version-specific control files for documentdb_core
        if [ -f $out/share/postgresql/extension/documentdb_core.control ]; then
          sed -e "/^default_version =/d" \
              -e "s|^module_pathname = .*|module_pathname = '\$libdir/pg_documentdb_core-${version}'|" \
            $out/share/postgresql/extension/documentdb_core.control > \
            $out/share/postgresql/extension/documentdb_core--${version}.control
          rm $out/share/postgresql/extension/documentdb_core.control
        fi

        # Create version-specific control files for documentdb
        if [ -f $out/share/postgresql/extension/documentdb.control ]; then
          sed -e "/^default_version =/d" \
              -e "s|^module_pathname = .*|module_pathname = '\$libdir/pg_documentdb-${version}'|" \
            $out/share/postgresql/extension/documentdb.control > \
            $out/share/postgresql/extension/documentdb--${version}.control
          rm $out/share/postgresql/extension/documentdb.control
        fi

        # For the latest version, create default control files and symlinks
        if [[ "${version}" == "${latestVersion}" ]]; then
          # documentdb_core
          if [ -f $out/share/postgresql/extension/documentdb_core--${version}.control ]; then
            {
              echo "default_version = '${version}'"
              cat $out/share/postgresql/extension/documentdb_core--${version}.control
            } > $out/share/postgresql/extension/documentdb_core.control
          fi

          if [ -f $out/lib/pg_documentdb_core-${version}${postgresql.dlSuffix} ]; then
            ln -sfn pg_documentdb_core-${latestVersion}${postgresql.dlSuffix} \
                    $out/lib/pg_documentdb_core${postgresql.dlSuffix}
          fi

          # documentdb
          if [ -f $out/share/postgresql/extension/documentdb--${version}.control ]; then
            {
              echo "default_version = '${version}'"
              cat $out/share/postgresql/extension/documentdb--${version}.control
            } > $out/share/postgresql/extension/documentdb.control
          fi

          if [ -f $out/lib/pg_documentdb-${version}${postgresql.dlSuffix} ]; then
            ln -sfn pg_documentdb-${latestVersion}${postgresql.dlSuffix} \
                    $out/lib/pg_documentdb${postgresql.dlSuffix}
          fi

          # Copy SQL files
          cp $out/share/postgresql/extension/*.sql $out/share/postgresql/extension/ || true
        fi
      '';

      meta = with lib; {
        description = "MongoDB-compatible database engine built on PostgreSQL";
        longDescription = ''
          DocumentDB is an open-source document database platform that provides
          MongoDB-compatible API on PostgreSQL. It includes BSON datatype support,
          document operations, and indexing capabilities.
        '';
        homepage = "https://github.com/documentdb/documentdb";
        license = licenses.mit;
        broken = lib.versionOlder postgresql.version "15";
        inherit (postgresql.meta) platforms;
      };
    };
in
buildEnv {
  name = pname;
  paths = packages;

  pathsToLink = [
    "/lib"
    "/share/postgresql/extension"
  ];

  postBuild = ''
    # Verify library files are present (both pg_documentdb and pg_documentdb_core)
    echo "Checking for library files..."
    ls -la $out/lib/ || true
  '';

  passthru = {
    inherit versions numberOfVersions;
    pname = "${pname}-all";
    version =
      "multi-" + lib.concatStringsSep "-" (map (v: lib.replaceStrings [ "." ] [ "-" ] v) versions);
  };
}
