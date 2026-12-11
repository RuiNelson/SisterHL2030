cmake_minimum_required(VERSION 3.20)
# Set this before project() so compiler checks and every target use it.
if(CMAKE_HOST_APPLE AND NOT CMAKE_OSX_DEPLOYMENT_TARGET)
  set(CMAKE_OSX_DEPLOYMENT_TARGET "11.0" CACHE STRING "Minimum supported macOS" FORCE)
endif()
# Bump this when shipping a user-visible driver change. The git sha is
# appended automatically so an install can be matched to a exact build.
project(sisterhl2030 VERSION 1.1.1 LANGUAGES CXX)

set(SISTER_GENERATED_DIR "${CMAKE_BINARY_DIR}/generated")
add_custom_target(sister_version
  COMMAND ${CMAKE_COMMAND}
    -DSISTER_VERSION=${PROJECT_VERSION}
    -DSISTER_SOURCE_DIR=${CMAKE_SOURCE_DIR}
    -DSISTER_OUTPUT=${SISTER_GENERATED_DIR}/version.h
    -P ${CMAKE_SOURCE_DIR}/cmake/write_version.cmake
  BYPRODUCTS "${SISTER_GENERATED_DIR}/version.h"
  COMMENT "Checking driver version"
)
# So the first compile after a fresh configure does not race the header.
execute_process(
  COMMAND ${CMAKE_COMMAND}
    -DSISTER_VERSION=${PROJECT_VERSION}
    -DSISTER_SOURCE_DIR=${CMAKE_SOURCE_DIR}
    -DSISTER_OUTPUT=${SISTER_GENERATED_DIR}/version.h
    -P ${CMAKE_SOURCE_DIR}/cmake/write_version.cmake)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
if(APPLE)
  add_compile_options(-Werror=unguarded-availability-new)
endif()

# Build for the architecture cmake itself is running as (arm64 on Apple
# Silicon, x86_64 on an Intel Mac or under `arch -x86_64`). Override with
# -DCMAKE_OSX_ARCHITECTURES=... to cross-compile the encoder and tools. The
# PAPPL printer application is one architecture per build tree; a universal
# binary is made by lipo-ing two of them (see Scripts/build_distribution_packages.sh).
if(APPLE AND NOT CMAKE_OSX_ARCHITECTURES)
  set(CMAKE_OSX_ARCHITECTURES "${CMAKE_HOST_SYSTEM_PROCESSOR}" CACHE STRING
      "macOS architectures" FORCE)
endif()

# Smallest shipping code. CMake's Release default is -O3 (speed, larger
# __text). Atkinson's extra RAM during a job is transient and fine.
string(REPLACE "-O3" "-Os" CMAKE_CXX_FLAGS_RELEASE "${CMAKE_CXX_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_RELEASE "${CMAKE_CXX_FLAGS_RELEASE}" CACHE STRING
    "Flags used by the CXX compiler during RELEASE builds." FORCE)

function(sister_compile_small tgt)
  target_compile_options(${tgt} PRIVATE
    $<$<OR:$<CXX_COMPILER_ID:Clang>,$<CXX_COMPILER_ID:AppleClang>,$<CXX_COMPILER_ID:GNU>>:-fno-exceptions;-fno-rtti>)
endfunction()

function(sister_strip tgt)
  if(NOT CMAKE_STRIP)
    return()
  endif()
  add_custom_command(TARGET ${tgt} POST_BUILD
    COMMAND ${CMAKE_STRIP} "$<TARGET_FILE:${tgt}>"
    COMMENT "Stripping ${tgt}")
endfunction()

add_library(sisterhl2030_encoder STATIC
  src/encoder/job.cc
  src/encoder/line.cc
  src/encoder/halftone.cc
  src/encoder/sister_encoder.cc
)
target_include_directories(sisterhl2030_encoder PUBLIC src)
target_compile_options(sisterhl2030_encoder PRIVATE
  $<$<OR:$<CXX_COMPILER_ID:Clang>,$<CXX_COMPILER_ID:AppleClang>,$<CXX_COMPILER_ID:GNU>>:-Wall;-Wextra;-Wpedantic>
)
sister_compile_small(sisterhl2030_encoder)

# The halftone screen is no longer a build option: both are compiled in, and
# sister-printer-app picks one per job from its print-style attribute (see
# kScreens in src/encoder/halftone.h). Drop the old cache entry so an existing
# build tree says so once instead of silently ignoring it.
if(DEFINED CACHE{SISTER_HALFTONE_SCREEN})
  message(WARNING
    "SISTER_HALFTONE_SCREEN is gone: one build prints both styles, chosen per "
    "job by print-style (pencil or newspaper). Removing it from the cache.")
  unset(SISTER_HALFTONE_SCREEN CACHE)
endif()

add_executable(sister-rawtobr src/tools/rawtobr.cpp)
target_link_libraries(sister-rawtobr PRIVATE sisterhl2030_encoder)
sister_compile_small(sister-rawtobr)
sister_strip(sister-rawtobr)

add_executable(sister-preview src/tools/preview_halftone.cpp)
target_link_libraries(sister-preview PRIVATE sisterhl2030_encoder)
sister_compile_small(sister-preview)
sister_strip(sister-preview)

add_executable(rastertosisterhl2030 src/cups/rastertosisterhl2030.cpp)
target_include_directories(rastertosisterhl2030 PRIVATE src)
target_link_libraries(rastertosisterhl2030 PRIVATE sisterhl2030_encoder cups cupsimage)
target_compile_options(rastertosisterhl2030 PRIVATE
  $<$<OR:$<CXX_COMPILER_ID:Clang>,$<CXX_COMPILER_ID:AppleClang>,$<CXX_COMPILER_ID:GNU>>:-Wall;-Wextra;-Wpedantic>
)
sister_compile_small(rastertosisterhl2030)
sister_strip(rastertosisterhl2030)

add_library(sisterhl2030_status src/status/pjl.cc)
target_include_directories(sisterhl2030_status PUBLIC src)
target_compile_options(sisterhl2030_status PRIVATE
  $<$<OR:$<CXX_COMPILER_ID:Clang>,$<CXX_COMPILER_ID:AppleClang>,$<CXX_COMPILER_ID:GNU>>:-Wall;-Wextra;-Wpedantic>
)
sister_compile_small(sisterhl2030_status)

if(APPLE)
  add_executable(sister-status
    src/tools/sister_status.cpp
    src/status/usb_printer.cc
    ${SISTER_GENERATED_DIR}/version.h
  )
  target_include_directories(sister-status PRIVATE src ${SISTER_GENERATED_DIR})
  target_link_libraries(sister-status PRIVATE sisterhl2030_status
    "-framework IOKit" "-framework CoreFoundation")
  target_compile_options(sister-status PRIVATE
    $<$<OR:$<CXX_COMPILER_ID:Clang>,$<CXX_COMPILER_ID:AppleClang>,$<CXX_COMPILER_ID:GNU>>:-Wall;-Wextra;-Wpedantic>
  )
  sister_compile_small(sister-status)
  add_dependencies(sister-status sister_version)
  sister_strip(sister-status)
endif()

# PAPPL printer application (the shipping driver). PAPPL is not packaged for
# Homebrew, so we fetch a pinned release and build it at configure time -- that
# way pkg-config can report the link line, which carries absolute Homebrew
# paths and -framework flags.
option(SISTER_WITH_PAPPL "Build the PAPPL printer application" OFF)

if(SISTER_WITH_PAPPL)
  if(NOT CMAKE_OSX_ARCHITECTURES MATCHES "^(arm64|x86_64)$")
    message(FATAL_ERROR
      "SISTER_WITH_PAPPL builds one architecture per build tree (arm64 or "
      "x86_64), got CMAKE_OSX_ARCHITECTURES='${CMAKE_OSX_ARCHITECTURES}'. "
      "PAPPL's static dependencies (OpenSSL, libpng, libusb) are single-arch "
      "Homebrew archives, so build each architecture separately and lipo the "
      "results together.")
  endif()
  set(PAPPL_ARCH ${CMAKE_OSX_ARCHITECTURES})

  set(PAPPL_VERSION 1.4.13)
  set(PAPPL_SHA256 f8d955949dfe7f9377e65df7f280df6789d8a5c0ac3566ce346dfc2fd1cbc79e)
  set(PAPPL_PREFIX ${CMAKE_BINARY_DIR}/pappl)
  set(PAPPL_PC ${PAPPL_PREFIX}/lib/pkgconfig/pappl.pc)
  # Bump when cmake/patch_pappl_idle.cmake or the configure line changes so
  # the next cmake run rebuilds libpappl instead of reusing a fat/AppKit build.
  # The version and the architecture are part of the value, so bumping
  # PAPPL_VERSION or re-pointing a build tree at the other architecture
  # rebuilds it too.
  set(PAPPL_STAMP_VALUE "text-11-${PAPPL_VERSION}-${PAPPL_ARCH}-macos${CMAKE_OSX_DEPLOYMENT_TARGET}")
  set(PAPPL_STAMP ${PAPPL_PREFIX}/.sister-pappl-stamp)

  set(_pappl_stamp_now "")
  if(EXISTS ${PAPPL_STAMP})
    file(READ ${PAPPL_STAMP} _pappl_stamp_now)
    string(STRIP "${_pappl_stamp_now}" _pappl_stamp_now)
  endif()

  if(NOT _pappl_stamp_now STREQUAL PAPPL_STAMP_VALUE)
    set(_pappl_tar ${CMAKE_BINARY_DIR}/pappl-${PAPPL_VERSION}.tar.gz)
    set(_pappl_src ${CMAKE_BINARY_DIR}/pappl-${PAPPL_VERSION})
    if(NOT EXISTS ${_pappl_tar})
      message(STATUS "Fetching PAPPL ${PAPPL_VERSION}")
      file(DOWNLOAD
        https://github.com/michaelrsweet/pappl/releases/download/v${PAPPL_VERSION}/pappl-${PAPPL_VERSION}.tar.gz
        ${_pappl_tar}
        EXPECTED_HASH SHA256=${PAPPL_SHA256}
        SHOW_PROGRESS)
    endif()
    # Re-extract so the idle patches land on a clean tree, not a previously
    # patched copy.
    file(REMOVE_RECURSE ${_pappl_src} ${PAPPL_PREFIX})
    file(ARCHIVE_EXTRACT INPUT ${_pappl_tar} DESTINATION ${CMAKE_BINARY_DIR})
    execute_process(
      COMMAND ${CMAKE_COMMAND}
              -DPAPPL_SRC=${_pappl_src}
              -P ${CMAKE_SOURCE_DIR}/cmake/patch_pappl_idle.cmake
      RESULT_VARIABLE _pappl_patch)
    if(NOT _pappl_patch EQUAL 0)
      message(FATAL_ERROR "PAPPL idle patch failed")
    endif()
    # 1.4.x builds against the CUPS 2.3 that ships with macOS; 2.x would drag
    # in libcups 3. --disable-shared keeps the app a single binary.
    execute_process(
      COMMAND ${CMAKE_COMMAND} -E env
              MACOSX_DEPLOYMENT_TARGET=${CMAKE_OSX_DEPLOYMENT_TARGET}
              ${_pappl_src}/configure --prefix=${PAPPL_PREFIX}
              --enable-libusb --disable-libjpeg --disable-shared
              --with-dnssd=mdnsresponder
      WORKING_DIRECTORY ${_pappl_src}
      RESULT_VARIABLE _pappl_conf
      OUTPUT_FILE ${CMAKE_BINARY_DIR}/pappl-configure.log
      ERROR_FILE ${CMAKE_BINARY_DIR}/pappl-configure.log)
    if(NOT _pappl_conf EQUAL 0)
      message(FATAL_ERROR "PAPPL configure failed, see pappl-configure.log")
    endif()
    execute_process(
      COMMAND ${CMAKE_COMMAND}
              -DPAPPL_SRC=${_pappl_src}
              -DPAPPL_MAKEDEFS=${_pappl_src}/Makedefs
              -DPAPPL_ARCH=${PAPPL_ARCH}
              -P ${CMAKE_SOURCE_DIR}/cmake/patch_pappl_idle.cmake
      RESULT_VARIABLE _pappl_mkpatch)
    if(NOT _pappl_mkpatch EQUAL 0)
      message(FATAL_ERROR "PAPPL Makedefs patch failed")
    endif()
    execute_process(
      COMMAND ${CMAKE_COMMAND} -E env
              MACOSX_DEPLOYMENT_TARGET=${CMAKE_OSX_DEPLOYMENT_TARGET}
              make -j install
      WORKING_DIRECTORY ${_pappl_src}
      RESULT_VARIABLE _pappl_make
      OUTPUT_FILE ${CMAKE_BINARY_DIR}/pappl-build.log
      ERROR_FILE ${CMAKE_BINARY_DIR}/pappl-build.log)
    if(NOT _pappl_make EQUAL 0)
      message(FATAL_ERROR "PAPPL build failed, see pappl-build.log")
    endif()
    # configure still writes AppKit into pappl.pc; drop it so the app does not
    # link a UI framework the dummy status object never references.
    file(READ ${PAPPL_PC} _pappl_pc)
    string(REPLACE " -framework AppKit" "" _pappl_pc "${_pappl_pc}")
    file(WRITE ${PAPPL_PC} "${_pappl_pc}")
    file(WRITE ${PAPPL_STAMP} "${PAPPL_STAMP_VALUE}\n")
  endif()

  find_program(PKG_CONFIG_EXECUTABLE pkg-config REQUIRED)
  # Take the flags as one string: pkg-config emits "-framework CoreFoundation",
  # which CMake's list handling splits into two broken arguments.
  execute_process(
    COMMAND ${CMAKE_COMMAND} -E env PKG_CONFIG_PATH=${PAPPL_PREFIX}/lib/pkgconfig
            ${PKG_CONFIG_EXECUTABLE} --libs pappl
    OUTPUT_VARIABLE PAPPL_LINK_FLAGS OUTPUT_STRIP_TRAILING_WHITESPACE
    COMMAND_ERROR_IS_FATAL ANY)
  string(REPLACE "-framework AppKit" "" PAPPL_LINK_FLAGS "${PAPPL_LINK_FLAGS}")
  string(STRIP "${PAPPL_LINK_FLAGS}" PAPPL_LINK_FLAGS)

  # PAPPL wants OpenSSL, libpng and libusb, and its pkg-config line points at
  # wherever the build machine's package manager keeps them. Linked that way
  # the binary carries absolute LC_LOAD_DYLIB paths into someone's Homebrew
  # tree, with no rpath and no fallback -- so the shipped .pkg only runs on a
  # Mac that has the same formulae installed, which is not a dependency an
  # installer can have. The system OpenSSL cannot stand in either: macOS keeps
  # LibreSSL inside the dyld shared cache only, with no file on disk, no SDK
  # stub and no headers, so `ld` reports "library 'ssl' not found" and there is
  # nothing to link against. PAPPL cannot drop it -- its configure takes
  # --with-tls=gnutls|libressl|openssl and has no "none", even though the app
  # passes PAPPL_SOPTIONS_NO_TLS and never serves https.
  #
  # So link the static archives, by absolute path, and let -dead_strip discard
  # everything unreferenced. Everything left on the line is a system library.
  # `Scripts/build_distribution_packages.sh` checks the result.
  set(SISTER_STATIC_ARCHIVES "")
  string(REGEX MATCHALL "-L[^ ]+" _sister_libdirs "${PAPPL_LINK_FLAGS}")
  set(_sister_hints "")
  foreach(_dir IN LISTS _sister_libdirs)
    string(SUBSTRING "${_dir}" 2 -1 _dir)
    list(APPEND _sister_hints "${_dir}")
  endforeach()
  foreach(_lib ssl crypto png16 usb-1.0)
    string(MAKE_C_IDENTIFIER "${_lib}" _tag)
    unset(SISTER_STATIC_${_tag} CACHE)
    find_library(SISTER_STATIC_${_tag} NAMES lib${_lib}.a
                 HINTS ${_sister_hints} NO_DEFAULT_PATH)
    if(NOT SISTER_STATIC_${_tag})
      message(FATAL_ERROR
        "No static lib${_lib}.a beside the dylib PAPPL linked. The shipped "
        "binary must not load it from a package manager prefix at runtime.")
    endif()
    # A Homebrew prefix holds one architecture: arm64 under /opt/homebrew,
    # x86_64 under /usr/local. Catch the mismatch here, not as an ld warning
    # about "archive member's cputype" that names no cause.
    execute_process(
      COMMAND lipo -archs "${SISTER_STATIC_${_tag}}"
      OUTPUT_VARIABLE _sister_lib_archs OUTPUT_STRIP_TRAILING_WHITESPACE
      RESULT_VARIABLE _sister_lipo)
    if(NOT _sister_lipo EQUAL 0 OR NOT _sister_lib_archs MATCHES "(^| )${PAPPL_ARCH}( |$)")
      message(FATAL_ERROR
        "${SISTER_STATIC_${_tag}} is built for '${_sister_lib_archs}', not "
        "${PAPPL_ARCH}. For x86_64 on an Apple Silicon Mac, run "
        "Scripts/build_x86_64_deps.sh and configure with "
        "PKG_CONFIG_PATH=<its prefix>/lib/pkgconfig.")
    endif()
    list(APPEND SISTER_STATIC_ARCHIVES "${SISTER_STATIC_${_tag}}")
    string(REPLACE "." "\\." _pat "${_lib}")
    string(REGEX REPLACE "(^| )-l${_pat}($| )" " " PAPPL_LINK_FLAGS
           "${PAPPL_LINK_FLAGS}")
  endforeach()
  # Every -L pointed at one of those prefixes or at PAPPL's own; the archives
  # are absolute now, so only PAPPL's is still needed.
  string(REGEX REPLACE "-L[^ ]+" "" PAPPL_LINK_FLAGS "${PAPPL_LINK_FLAGS}")
  string(REGEX REPLACE " +" " " PAPPL_LINK_FLAGS "${PAPPL_LINK_FLAGS}")
  string(STRIP "${PAPPL_LINK_FLAGS}" PAPPL_LINK_FLAGS)
  string(REPLACE ";" " " _sister_archives_flags "${SISTER_STATIC_ARCHIVES}")
  # What the archives need that the dylibs used to pull in for themselves:
  # zlib and Security for OpenSSL, the Objective-C runtime for libusb.
  set(PAPPL_LINK_FLAGS
      "-L${PAPPL_PREFIX}/lib ${PAPPL_LINK_FLAGS} ${_sister_archives_flags} \
-lz -lobjc -framework Security")
  string(REGEX REPLACE "[ \n]+" " " PAPPL_LINK_FLAGS "${PAPPL_LINK_FLAGS}")

  add_executable(sister-printer-app
    src/pappl/sister_app.cpp
    ${SISTER_GENERATED_DIR}/version.h)
  target_include_directories(sister-printer-app PRIVATE src ${PAPPL_PREFIX}/include
                                                         ${SISTER_GENERATED_DIR})
  target_link_libraries(sister-printer-app PRIVATE sisterhl2030_encoder
                                                     sisterhl2030_status)
  set_target_properties(sister-printer-app PROPERTIES
    LINK_FLAGS "${PAPPL_LINK_FLAGS} -Wl,-dead_strip -Wl,-x")
  target_compile_options(sister-printer-app PRIVATE
    $<$<OR:$<CXX_COMPILER_ID:Clang>,$<CXX_COMPILER_ID:AppleClang>,$<CXX_COMPILER_ID:GNU>>:-Wall;-Wextra>
  )
  sister_compile_small(sister-printer-app)
  add_dependencies(sister-printer-app sister_version)
  sister_strip(sister-printer-app)
endif()

add_executable(test_encoder tests/test_encoder.cpp)
target_link_libraries(test_encoder PRIVATE sisterhl2030_encoder)

add_executable(test_status tests/test_status.cpp)
target_link_libraries(test_status PRIVATE sisterhl2030_status)

enable_testing()
add_test(NAME encoder COMMAND test_encoder)
add_test(NAME status COMMAND test_status)
add_test(NAME tool_regressions
  COMMAND python3 ${CMAKE_SOURCE_DIR}/tests/test_tools.py $<TARGET_FILE:sister-rawtobr>)
if(APPLE)
  add_test(NAME version_freshness
    COMMAND python3 ${CMAKE_SOURCE_DIR}/tests/test_version.py ${CMAKE_COMMAND})
  set_tests_properties(version_freshness PROPERTIES TIMEOUT 90)
endif()
if(SISTER_WITH_PAPPL)
  add_test(NAME pappl_features
    COMMAND python3 ${CMAKE_SOURCE_DIR}/tests/test_pappl_features.py
            $<TARGET_FILE:sister-printer-app>)
  # About 25 print jobs, a few seconds each: every quality, every style and
  # each style's sizes, and the other settings.
  set_tests_properties(pappl_features PROPERTIES TIMEOUT 300)
  add_test(NAME pappl_regressions
    COMMAND python3 ${CMAKE_SOURCE_DIR}/tests/test_pappl_regressions.py
            $<TARGET_FILE:sister-printer-app> $<TARGET_FILE:write_test_raster>)
  set_tests_properties(pappl_regressions PROPERTIES TIMEOUT 120)
  add_executable(write_test_raster tests/write_test_raster.cpp)
  target_link_libraries(write_test_raster PRIVATE cups cupsimage)
  add_executable(test_device tests/test_device.cpp)
  target_include_directories(test_device PRIVATE ${PAPPL_PREFIX}/include)
  set_target_properties(test_device PROPERTIES LINK_FLAGS "${PAPPL_LINK_FLAGS}")
  add_test(NAME device_flush COMMAND test_device)
  add_test(NAME driver_version
    COMMAND ${CMAKE_BINARY_DIR}/sister-printer-app --version)
  set_tests_properties(driver_version PROPERTIES
    PASS_REGULAR_EXPRESSION "^${PROJECT_VERSION}\\+")
endif()

# No classic PPD is shipped: the queue is created from Apple's ipp2ppd, and
# the installer deletes any Sister PPD left by earlier versions. Advertised
# attributes live in driver_cb() in src/pappl/sister_app.cpp.
# What an install consists of: the printer application and the status CLI.
# rastertosisterhl2030 is deliberately not installed -- the classic CUPS filter
# path is retired, and the binary is kept only as an encoder reference.
set(SISTER_INSTALL_DIR "/Library/Printers/SisterHL2030")
if(APPLE)
  install(TARGETS sister-status RUNTIME DESTINATION ${SISTER_INSTALL_DIR})
endif()
if(SISTER_WITH_PAPPL)
  install(TARGETS sister-printer-app RUNTIME DESTINATION ${SISTER_INSTALL_DIR})
endif()
