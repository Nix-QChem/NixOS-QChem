{ stdenv
, lib
, fetchFromGitHub
, which
, gfortran
, blas
, lapack
, fftw
, python3
, wfoverlap
, enablePysharc ? true
, hdf5
, hdf4
, netcdf
, libjpeg
}:

let
  version = "4.1.1";
  python = python3.withPackages (p: with p; [
    numpy
    openbabel-bindings
    setuptools
    scipy
    pyscf
    openmm
    numba
    h5py
    matplotlib
    pyparsing
    sympy
    pyyaml
    torch
    pytest
    ase
    opt-einsum
    threadpoolctl
  ]);

in
stdenv.mkDerivation (finalAttrs: {
  pname = "sharc";
  inherit version;

  src = fetchFromGitHub {
    owner = "sharc-md";
    repo = "sharc4";
    rev = "v${version}";
    hash = "sha256-Qvgg9v+YjjLOewhayywe6F2svDi/hdi6ymBJhPLtMIA=";
  };

  outputs = [ "out" "doc" "tests" ];

  # Needed to build with gcc-14
  env.NIX_CFLAGS_COMPILE = "-Wno-error=incompatible-pointer-types -Wno-error=int-conversion";

  passthru = { inherit python; };

  nativeBuildInputs = [ which gfortran ];
  buildInputs = [ blas lapack fftw python ]
    ++ lib.optionals enablePysharc ([ libjpeg hdf5 libjpeg netcdf ] ++ hdf4.all);

  patches = [ ./python-3.14.patch ];

  postPatch = ''
    # SHARC make file (dynamics fixes)
    sed -i 's:^EXEDIR.*=.*:EXEDIR = ''${out}/bin:' source/Makefile;

    # Fix logical comparisons using == (hard error in gcc-14+ gfortran)
    substituteInPlace source/data_extractor_NetCDFmodule.f90 \
      --replace-fail 'laser_b==.false.' 'laser_b .eqv. .false.' \
      --replace-fail 'laser_egrad==.false.' 'laser_egrad .eqv. .false.' \
      --replace-fail 'laser_e==.true.' 'laser_e .eqv. .true.'

    # purify output
    substituteInPlace source/Makefile \
      --replace-fail 'shell date' "shell echo $SOURCE_DATE_EPOCH" \
      --replace-fail 'shell hostname' 'shell echo nixos' \
      --replace-fail 'shell pwd' 'shell echo nixos' \
      --replace-fail '-ldf' '-lhdf'

    patchShebangs wfoverlap/scripts
  '';

  configurePhase = lib.optionalString (!enablePysharc) ''
    runHook preConfigure

    substituteInPlace source/Makefile \
      --replace-fail 'USE_PYSHARC := true' 'USE_PYSHARC := false'

    runHook postConfigure
  '';

  buildPhase = ''
    runHook preBuild

    ${lib.optionalString enablePysharc ''
      cd pysharc
      make ${builtins.toString finalAttrs.makeFlags}
      make install ${builtins.toString finalAttrs.makeFlags}
      cd ..
    ''}

    cd source
    make ${builtins.toString finalAttrs.makeFlags}

    runHook postBuild
  '';

  makeFlags = [
    "USE_COMPILER=gnu"
    "USE_LIBS=gnu"
  ];

  enableParallelBuilding = false; # Totally wrong order otherwise

  installPhase = ''
    runHook preInstall

    mkdir -p $out/bin

    make install ${builtins.toString finalAttrs.makeFlags}
    cd ..

    # sharcvars point to the build directory, redirect them to $out
    for f in $out/bin/sharcvars.sh $out/bin/sharcvars.csh; do
      substituteInPlace $f \
        --replace-fail "$PWD/bin" "$out/bin" \
        --replace-fail "$PWD/lib" "$out/${python3.sitePackages}" \
        ${lib.optionalString enablePysharc ''--replace-fail "$PWD/pysharc" "$out/${python3.sitePackages}"''}
    done

    cp -u bin/* $out/bin
    cp wfoverlap/scripts/* $out/bin
    cp ${wfoverlap}/bin/wfoverlap.x $out/bin/wfoverlap_ascii.x
    ln $out/bin/wfoverlap_ascii.x $out/bin/wfoverlap.x

    mkdir -p $out/${python3.sitePackages}
    cp -r lib/* $out/${python3.sitePackages}/.
  '' + lib.optionalString enablePysharc ''
    # pysharc extension module (sharc.sharc), needed by driver.py
    cp -r pysharc/sharc $out/${python3.sitePackages}/
  '' + ''

    mkdir -p $doc/share/sharc/tests
    cp doc/* $doc/share/sharc

    mkdir -p $tests/share/sharc/tests
    cp -r tests/* $tests/share/sharc/tests

    chmod +x $out/bin/*

    runHook postInstall
  '';

  postFixup = ''
    for i in $(find $tests/share -name run.sh); do
      # shebang is broken (missing !)
      echo "fixing $i"
      sed -i '1s:.*:#!${stdenv.shell}:' $i
      sed -i "s:\$SHARC:$out/bin:" $i
      sed -i 's/cd \$COPY_DIR/cd $COPY_DIR\;chmod -R +w \*/' $i
    done
  '' + lib.optionalString enablePysharc ''
    # let the pysharc extension find libsharc.so/libsharcnc.so
    patchelf --add-rpath $out/${python3.sitePackages} \
      $out/${python3.sitePackages}/sharc/sharc.*.so
  '';

  meta = with lib; {
    description = "Molecular dynamics (MD) program suite for excited states";
    homepage = "https://www.sharc-md.org";
    license = licenses.gpl3;
    maintainers = [ maintainers.markuskowa ];
    platforms = platforms.linux;
  };
})
