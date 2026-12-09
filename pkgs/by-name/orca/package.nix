{ lib
, stdenv
, requireFile
, autoPatchelfHook
, makeWrapper
, openmpi
, openssh
, xtb
, enableAvx2 ? stdenv.hostPlatform.avx2Support

# Provide path to a custom script for otool_external
, withCustomOtoolExternal ? false
, customOtoolExternal ? null
}:


assert withCustomOtoolExternal -> customOtoolExternal != null;

stdenv.mkDerivation (finalAttrs: {
  pname = "orca";
  version = "7.0.0";

  src = let
      version = lib.replaceString "." "_" finalAttrs.version;
    in if enableAvx2 then
      requireFile {
          name = "orca_${version}_linux_x86-64_shared_openmpi418_avx2.tar.xz";
          sha256 = "sha256-6bDTewhmKzehhbbzo3Rng5dOrr9IC9v8nqXBSMGB65Q=";
          url = "https://orcaforum.kofo.mpg.de/app.php/portal";
      } else
      requireFile {
        name = "orca_${version}_linux_x86-64_shared_openmpi418.tar.xz";
        sha256 = "sha256-s3N8mupmSv9B8LsTzp9fV8jZyASuAhZ/3gKJujWaSJA=";
        url = "https://orcaforum.kofo.mpg.de/app.php/portal";
      };

  nativeBuildInputs = [ autoPatchelfHook makeWrapper ];
  buildInputs = [ openmpi stdenv.cc.cc.lib ];

  installPhase = ''
    runHook preInstall

    mkdir -p $out/bin $out/lib

    cp autoci_* $out/bin
    cp openCOSMORS $out/bin
    cp orca_* $out/bin
    cp orca $out/bin
    cp otool_* $out/bin
    cp -r datasets $out/bin

    cp -r lib/* $out/lib/.

    wrapProgram $out/bin/orca --prefix PATH : '${lib.getBin openmpi}/bin:${lib.getBin openssh}/bin'

    # ORCA >= 6.0.1 comes with its own xTB binary.
    # We replace it with ours to get optimisation and patches
    rm $out/bin/otool_xtb
    ln -s ${lib.getBin xtb}/bin/xtb $out/bin/otool_xtb
    ${lib.optionalString withCustomOtoolExternal "ln -s ${customOtoolExternal} $out/bin/otool_external"}

    # FIXME: remove ML DFT to avoid pulling in pyTorch as a dependency
    rm $out/bin/otool_skala

    runHook postInstall
  '';

  doInstallCheck = true;

  installCheckPhase = ''
    cat << EOF > inp
    ! RHF STO-3G NORI PATOM
    %output
    PrintLevel=Normal
    Print[ P_MOs         ] 1
    end
    %pal nprocs 4 #### no. of procs #####
    end
    %maxcore 1000
    #### give all coords in Angstrom #######
    * xyz 0 1
    O       0.000000  0.000000  0.000000
    H       0.758602  0.000000  0.504284
    H       0.758602  0.000000 -0.504284
    *
    EOF

    export OMPI_MCA_rmaps_base_oversubscribe=1
    $out/bin/orca inp > log

    echo "Check for successful run:"
    grep "ORCA TERMINATED NORMALLY" log
    echo "Check for correct energy:"
    grep "FINAL SINGLE POINT ENERGY" log | grep 74.880174
  '';

  passthru = { mpi = openmpi; };

  meta = with lib; {
    description = "Ab initio quantum chemistry program package";
    homepage = "https://orcaforum.kofo.mpg.de/";
    license = licenses.unfree;
    maintainers = [ maintainers.markuskowa maintainers.sheepforce ];
    platforms = [ "x86_64-linux" ];
  };
})
