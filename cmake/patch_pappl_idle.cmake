# Shrink PAPPL's idle footprint for a LaunchDaemon that never shows a UI.
#
# Applied to the extracted PAPPL ${PAPPL_VERSION} tree:
#   - English-only catalogs (the other eight languages are ~450 KB of
#     __cstring plus thousands of strdup pairs at startup)
#   - Skip cupsSetServerCredentials when PAPPL_SOPTIONS_NO_TLS is set
#     (otherwise PAPPL mints a self-signed cert on every boot)
#   - After configure: dummy status UI so AppKit is not linked,
#     single-architecture (PAPPL_ARCH) so the static lib is not a fat
#     x86_64+arm64 archive,
#     -Os without -g / -fPIC so the .a is size-optimised, not a debug PIC build
#   - Compile-out raw sockets, USB gadget, and TLS/network/security/log web
#     pages so ld does not pull printer-raw/usb/httpmon or those HTML handlers
#
# It also carries behavioural fixes that are not about size: the device read
# timeouts, which upstream sets to ten seconds; the short-write loop in
# pappl_write(); the CLI's misplaced printer-uri, which broke `modify -u`;
# a printer-dns-sd-name that can be set and turned off; and 1.4.13's
# listener pause, which stalled new connections (all below).
#
# Inputs: PAPPL_SRC (required), PAPPL_MAKEDEFS (optional, post-configure),
# PAPPL_ARCH (arm64 or x86_64; default arm64, used with PAPPL_MAKEDEFS)

if(NOT PAPPL_SRC)
  message(FATAL_ERROR "PAPPL_SRC is not set")
endif()

function(sister_replace file old new)
  file(READ "${file}" _c)
  string(FIND "${_c}" "${old}" _pos)
  if(_pos EQUAL -1)
    message(FATAL_ERROR "patch_pappl_idle: pattern not found in ${file}")
  endif()
  string(REPLACE "${old}" "${new}" _c "${_c}")
  file(WRITE "${file}" "${_c}")
endfunction()

if(PAPPL_MAKEDEFS)
  sister_replace("${PAPPL_MAKEDEFS}"
    "system-status-macos.o"
    "system-status-dummy.o")
  sister_replace("${PAPPL_MAKEDEFS}"
    "-framework AppKit "
    "")
  # PAPPL's Darwin defaults bake both Intel and Apple Silicon into OPTIM
  # ("-arch x86_64 -arch arm64"). Keep only the slice this build is for; the
  # shipped universal binary is two thin builds joined with lipo, because the
  # static OpenSSL/libpng/libusb archives it links are single-architecture.
  if(NOT PAPPL_ARCH)
    set(PAPPL_ARCH arm64)
  endif()
  if(PAPPL_ARCH STREQUAL "arm64")
    sister_replace("${PAPPL_MAKEDEFS}" "-arch x86_64 " "")
  elseif(PAPPL_ARCH STREQUAL "x86_64")
    sister_replace("${PAPPL_MAKEDEFS}" " -arch arm64" "")
  else()
    message(FATAL_ERROR "patch_pappl_idle: PAPPL_ARCH must be arm64 or x86_64")
  endif()
  # -g pulls DWARF into the static lib; -fPIC is for dylibs, not this archive.
  sister_replace("${PAPPL_MAKEDEFS}"
    "-g -Os"
    "-Os")
  sister_replace("${PAPPL_MAKEDEFS}"
    "-fPIC  "
    "")
  return()
endif()

sister_replace("${PAPPL_SRC}/pappl/loc.c"
"#include \"loc-private.h\"
#include \"strings/de_strings.h\"
#include \"strings/en_strings.h\"
#include \"strings/es_strings.h\"
#include \"strings/fr_strings.h\"
#include \"strings/it_strings.h\"
#include \"strings/ja_strings.h\"
#include \"strings/nb-NO_strings.h\"
#include \"strings/pl_strings.h\"
#include \"strings/tr_strings.h\"
"
"#include \"loc-private.h\"
#include \"strings/en_strings.h\"
")

sister_replace("${PAPPL_SRC}/pappl/loc.c"
"  r.language = \"de\";
  r.data     = (const void *)de_strings;

  _papplLocCreate(system, &r);

  r.language = \"en\";
  r.data     = (const void *)en_strings;

  _papplLocCreate(system, &r);

  r.language = \"es\";
  r.data     = (const void *)es_strings;

  _papplLocCreate(system, &r);

  r.language = \"fr\";
  r.data     = (const void *)fr_strings;

  _papplLocCreate(system, &r);

  r.language = \"it\";
  r.data     = (const void *)it_strings;

  _papplLocCreate(system, &r);

  r.language = \"ja\";
  r.data     = (const void *)ja_strings;

  _papplLocCreate(system, &r);

  r.language = \"nb-NO\";
  r.data     = (const void *)nb_NO_strings;

  _papplLocCreate(system, &r);

  r.language = \"pl\";
  r.data     = (const void *)pl_strings;

  _papplLocCreate(system, &r);

  r.language = \"tr\";
  r.data     = (const void *)tr_strings;

  _papplLocCreate(system, &r);
"
"  r.language = \"en\";
  r.data     = (const void *)en_strings;

  _papplLocCreate(system, &r);
")

sister_replace("${PAPPL_SRC}/pappl/loc.c"
"    if (!strncmp(loc_default.name, \"de\", 2))
      r.data = (const void *)de_strings;
    else if (!strncmp(loc_default.name, \"en\", 2))
      r.data = (const void *)en_strings;
    else if (!strncmp(loc_default.name, \"es\", 2))
      r.data = (const void *)es_strings;
    else if (!strncmp(loc_default.name, \"fr\", 2))
      r.data = (const void *)fr_strings;
    else if (!strncmp(loc_default.name, \"it\", 2))
      r.data = (const void *)it_strings;
    else if (!strncmp(loc_default.name, \"ja\", 2))
      r.data = (const void *)ja_strings;
    else if (!strncmp(loc_default.name, \"nb\", 2))
      r.data = (const void *)nb_NO_strings;
    else if (!strncmp(loc_default.name, \"pl\", 2))
      r.data = (const void *)pl_strings;
    else if (!strncmp(loc_default.name, \"tr\", 2))
      r.data = (const void *)tr_strings;
"
"    r.data = (const void *)en_strings;
")

sister_replace("${PAPPL_SRC}/pappl/system-accessors.c"
"  // Set the system TLS credentials...
  cupsSetServerCredentials(NULL, system->hostname, 1);
"
"  // Set the system TLS credentials...
  if (!(system->options & PAPPL_SOPTIONS_NO_TLS))
    cupsSetServerCredentials(NULL, system->hostname, 1);
"
)

sister_replace("${PAPPL_SRC}/pappl/system.c"
"  // Load base localizations...
  _papplLocLoadAll(system);
"
"  // English keys from _PAPPL_LOC are the UI strings; skip parsing the
  // catalog into thousands of strdup pairs at idle.
"
)

# Compile-out features this driver never enables so ld does not pull the
# corresponding .o files (USB gadget, raw sockets, HTTP monitor) or, for
# pages that live in system-webif.o with the home page, so -dead_strip can
# drop TLS/network/security/log HTML.
sister_replace("${PAPPL_SRC}/pappl/system.c"
"  if ((system->options & PAPPL_SOPTIONS_WEB_LOG) && system->log_file && strcmp(system->log_file, \"-\") && strcmp(system->log_file, \"syslog\"))
  {
    papplSystemAddResourceCallback(system, \"/logfile.txt\", \"text/plain\", (pappl_resource_cb_t)_papplSystemWebLogFile, system);
    papplSystemAddResourceCallback(system, \"/logs\", \"text/html\", (pappl_resource_cb_t)_papplSystemWebLogs, system);
    papplSystemAddLink(system, _PAPPL_LOC(\"View Logs\"), \"/logs\", PAPPL_LOPTIONS_LOGGING | PAPPL_LOPTIONS_HTTPS_REQUIRED);
  }
"
"#if 0 /* SisterHL2030: no web-log pages */
  if ((system->options & PAPPL_SOPTIONS_WEB_LOG) && system->log_file && strcmp(system->log_file, \"-\") && strcmp(system->log_file, \"syslog\"))
  {
    papplSystemAddResourceCallback(system, \"/logfile.txt\", \"text/plain\", (pappl_resource_cb_t)_papplSystemWebLogFile, system);
    papplSystemAddResourceCallback(system, \"/logs\", \"text/html\", (pappl_resource_cb_t)_papplSystemWebLogs, system);
    papplSystemAddLink(system, _PAPPL_LOC(\"View Logs\"), \"/logs\", PAPPL_LOPTIONS_LOGGING | PAPPL_LOPTIONS_HTTPS_REQUIRED);
  }
#endif
")

sister_replace("${PAPPL_SRC}/pappl/system.c"
"    if (system->options & PAPPL_SOPTIONS_WEB_NETWORK)
    {
      papplSystemAddResourceCallback(system, \"/network\", \"text/html\", (pappl_resource_cb_t)_papplSystemWebNetwork, system);
      papplSystemAddLink(system, _PAPPL_LOC(\"Network\"), \"/network\", PAPPL_LOPTIONS_OTHER | PAPPL_LOPTIONS_HTTPS_REQUIRED);
      if (system->wifi_join_cb && system->wifi_list_cb && system->wifi_status_cb)
        papplSystemAddResourceCallback(system, \"/network-wifi\", \"text/html\", (pappl_resource_cb_t)_papplSystemWebWiFi, system);
    }
    if (system->options & PAPPL_SOPTIONS_WEB_SECURITY)
    {
      papplSystemAddResourceCallback(system, \"/security\", \"text/html\", (pappl_resource_cb_t)_papplSystemWebSecurity, system);
      papplSystemAddLink(system, _PAPPL_LOC(\"Security\"), \"/security\", PAPPL_LOPTIONS_OTHER | PAPPL_LOPTIONS_HTTPS_REQUIRED);
    }
#if defined(HAVE_GNUTLS) || defined(HAVE_OPENSSL)
    if (system->options & PAPPL_SOPTIONS_WEB_TLS)
    {
      papplSystemAddResourceCallback(system, \"/tls-install-crt\", \"text/html\", (pappl_resource_cb_t)_papplSystemWebTLSInstall, system);
      papplSystemAddLink(system, _PAPPL_LOC(\"Install TLS Certificate\"), \"/tls-install-crt\", PAPPL_LOPTIONS_OTHER | PAPPL_LOPTIONS_HTTPS_REQUIRED);
      papplSystemAddResourceCallback(system, \"/tls-new-crt\", \"text/html\", (pappl_resource_cb_t)_papplSystemWebTLSNew, system);
      papplSystemAddLink(system, _PAPPL_LOC(\"Create New TLS Certificate\"), \"/tls-new-crt\", PAPPL_LOPTIONS_OTHER | PAPPL_LOPTIONS_HTTPS_REQUIRED);
      papplSystemAddResourceCallback(system, \"/tls-new-csr\", \"text/html\", (pappl_resource_cb_t)_papplSystemWebTLSNew, system);
      papplSystemAddLink(system, _PAPPL_LOC(\"Create TLS Certificate Request\"), \"/tls-new-csr\", PAPPL_LOPTIONS_OTHER | PAPPL_LOPTIONS_HTTPS_REQUIRED);
    }
#endif // HAVE_GNUTLS || HAVE_OPENSSL
"
"#if 0 /* SisterHL2030: no network/security/TLS web pages */
    if (system->options & PAPPL_SOPTIONS_WEB_NETWORK)
    {
      papplSystemAddResourceCallback(system, \"/network\", \"text/html\", (pappl_resource_cb_t)_papplSystemWebNetwork, system);
      papplSystemAddLink(system, _PAPPL_LOC(\"Network\"), \"/network\", PAPPL_LOPTIONS_OTHER | PAPPL_LOPTIONS_HTTPS_REQUIRED);
      if (system->wifi_join_cb && system->wifi_list_cb && system->wifi_status_cb)
        papplSystemAddResourceCallback(system, \"/network-wifi\", \"text/html\", (pappl_resource_cb_t)_papplSystemWebWiFi, system);
    }
    if (system->options & PAPPL_SOPTIONS_WEB_SECURITY)
    {
      papplSystemAddResourceCallback(system, \"/security\", \"text/html\", (pappl_resource_cb_t)_papplSystemWebSecurity, system);
      papplSystemAddLink(system, _PAPPL_LOC(\"Security\"), \"/security\", PAPPL_LOPTIONS_OTHER | PAPPL_LOPTIONS_HTTPS_REQUIRED);
    }
#if defined(HAVE_GNUTLS) || defined(HAVE_OPENSSL)
    if (system->options & PAPPL_SOPTIONS_WEB_TLS)
    {
      papplSystemAddResourceCallback(system, \"/tls-install-crt\", \"text/html\", (pappl_resource_cb_t)_papplSystemWebTLSInstall, system);
      papplSystemAddLink(system, _PAPPL_LOC(\"Install TLS Certificate\"), \"/tls-install-crt\", PAPPL_LOPTIONS_OTHER | PAPPL_LOPTIONS_HTTPS_REQUIRED);
      papplSystemAddResourceCallback(system, \"/tls-new-crt\", \"text/html\", (pappl_resource_cb_t)_papplSystemWebTLSNew, system);
      papplSystemAddLink(system, _PAPPL_LOC(\"Create New TLS Certificate\"), \"/tls-new-crt\", PAPPL_LOPTIONS_OTHER | PAPPL_LOPTIONS_HTTPS_REQUIRED);
      papplSystemAddResourceCallback(system, \"/tls-new-csr\", \"text/html\", (pappl_resource_cb_t)_papplSystemWebTLSNew, system);
      papplSystemAddLink(system, _PAPPL_LOC(\"Create TLS Certificate Request\"), \"/tls-new-csr\", PAPPL_LOPTIONS_OTHER | PAPPL_LOPTIONS_HTTPS_REQUIRED);
    }
#endif
#endif
")

sister_replace("${PAPPL_SRC}/pappl/system.c"
"    // Start the raw socket listeners as needed...
    if ((system->options & PAPPL_SOPTIONS_RAW_SOCKET) && printer->num_raw_listeners > 0)
    {
      pthread_t	tid;			// Thread ID

      papplLogPrinter(printer, PAPPL_LOGLEVEL_DEBUG, \"Starting socket listener thread.\");

      if (pthread_create(&tid, &tattr, (void *(*)(void *))_papplPrinterRunRaw, printer))
"
"#if 0 /* SisterHL2030: no raw sockets */
    // Start the raw socket listeners as needed...
    if ((system->options & PAPPL_SOPTIONS_RAW_SOCKET) && printer->num_raw_listeners > 0)
    {
      pthread_t	tid;			// Thread ID

      papplLogPrinter(printer, PAPPL_LOGLEVEL_DEBUG, \"Starting socket listener thread.\");

      if (pthread_create(&tid, &tattr, (void *(*)(void *))_papplPrinterRunRaw, printer))
")

sister_replace("${PAPPL_SRC}/pappl/system.c"
"	_papplRWUnlock(printer);
      }
    }
  }
  pthread_rwlock_unlock(&system->printers_rwlock);

  // Start the USB gadget as needed...
"
"	_papplRWUnlock(printer);
      }
    }
#endif
  }
  pthread_rwlock_unlock(&system->printers_rwlock);

  // Start the USB gadget as needed...
")

sister_replace("${PAPPL_SRC}/pappl/system.c"
"  // Start the USB gadget as needed...
  if ((system->options & PAPPL_SOPTIONS_USB_PRINTER) && (printer = papplSystemFindPrinter(system, NULL, system->default_printer_id, NULL)) != NULL)
  {
    pthread_t	tid;			// Thread ID

    papplLogPrinter(printer, PAPPL_LOGLEVEL_DEBUG, \"Starting USB listener thread.\");

    if (pthread_create(&tid, &tattr, (void *(*)(void *))_papplPrinterRunUSB, printer))
"
"#if 0 /* SisterHL2030: no USB gadget */
  // Start the USB gadget as needed...
  if ((system->options & PAPPL_SOPTIONS_USB_PRINTER) && (printer = papplSystemFindPrinter(system, NULL, system->default_printer_id, NULL)) != NULL)
  {
    pthread_t	tid;			// Thread ID

    papplLogPrinter(printer, PAPPL_LOGLEVEL_DEBUG, \"Starting USB listener thread.\");

    if (pthread_create(&tid, &tattr, (void *(*)(void *))_papplPrinterRunUSB, printer))
")

sister_replace("${PAPPL_SRC}/pappl/system.c"
"      _papplRWUnlock(printer);
    }
  }

  // Loop until we are shutdown or have a hard error...
  papplLog(system, PAPPL_LOGLEVEL_DEBUG, \"Entering run loop.\");
"
"      _papplRWUnlock(printer);
    }
  }
#endif

  // Loop until we are shutdown or have a hard error...
  papplLog(system, PAPPL_LOGLEVEL_DEBUG, \"Entering run loop.\");
")

# 1.4.13 pauses the listeners whenever they are listening, not only when the
# server is full, so they flip off and on with every pass of the run loop. On
# an "off" pass poll() watches no listener and sleeps until the next timer, up
# to 30 seconds, while a new connection waits: the CLI's `add` against a fresh
# server timed out, and so would the print dialog's queries. Upstream fixed it
# on the v1.4.x branch after the release; this is that fix.
sister_replace("${PAPPL_SRC}/pappl/system.c"
"    else if (system->listeners[0].events)
    {
      // Pause listening"
"    else if (system->num_clients >= system->max_clients && system->listeners[0].events)
    {
      // Pause listening")

sister_replace("${PAPPL_SRC}/pappl/printer.c"
"  // Add socket listeners...
  if (system->options & PAPPL_SOPTIONS_RAW_SOCKET)
  {
    if (_papplPrinterAddRawListeners(printer) && system->is_running)
"
"  // Add socket listeners...
#if 0 /* SisterHL2030: no raw sockets */
  if (system->options & PAPPL_SOPTIONS_RAW_SOCKET)
  {
    if (_papplPrinterAddRawListeners(printer) && system->is_running)
")

sister_replace("${PAPPL_SRC}/pappl/printer.c"
"	_papplRWUnlock(printer);
      }
    }
  }

  // Add icons...
  _papplSystemAddPrinterIcons(system, printer);
"
"	_papplRWUnlock(printer);
      }
    }
  }
#endif

  // Add icons...
  _papplSystemAddPrinterIcons(system, printer);
")

# papplDeviceRead is a blocking bulk transfer, not a poll, and upstream gives
# it ten seconds. status_cb has to drain the IN pipe between PJL transactions
# (the HL-2030's readback lags a command behind, so a reply block is always
# left over), and a drain costs one full timeout every time the pipe is
# already dry -- ten seconds of holding the device while the next job waits.
# The IOKit path in src/status/usb_printer.cc reads the same device in 20 ms
# slices, so half a second is still generous for an answer that is coming.
sister_replace("${PAPPL_SRC}/pappl/device-usb.c"
"&icount, 10000)) < 0)"
"&icount, 500)) < 0)")

# The same budget for socket devices, so Scripts/_fake_printer.py and
# tests/test_pappl_features.py exercise the timing the USB path actually has.
# Left at ten seconds, a status poll against the stand-in printer holds the
# device for the full ten rather than half a second, and the no-hardware
# workflow in CLAUDE.md stops reproducing what users see.
sister_replace("${PAPPL_SRC}/pappl/device-network.c"
"  // Only read if we have data to read within 10 seconds...
  data.fd      = sock->fd;
  data.events  = POLLIN;
  data.revents = 0;

  while ((nfds = poll(&data, 1, 10000)) < 0)"
"  // Only read if we have data to read within half a second...
  data.fd      = sock->fd;
  data.events  = POLLIN;
  data.revents = 0;

  while ((nfds = poll(&data, 1, 500)) < 0)")

# Silent data loss on every short write. pappl_write() passed the caller's
# buffer to the backend once and returned whatever came back; papplDeviceWrite()
# then zeroed bufused on anything that was not negative, and papplDeviceFlush()
# ignored the result outright -- so a partial transfer discarded the unwritten
# tail and still reported success upward. libusb bulk writes are the ones that
# do this (pappl_socket_write already loops), and a 600 dpi page goes through
# ~40 of these flushes, each one able to drop bytes into the middle of a band.
# The printer then reads a length or an opcode out of raster data and the rest
# of the page decodes as garbage.
#
# Fixing pappl_write() covers every backend at once: it is the only thing that
# calls write_cb, so no backend needs its own retry loop.
sister_replace("${PAPPL_SRC}/pappl/device.c"
"  ssize_t		count;		// Total bytes written


  gettimeofday(&starttime, NULL);

  count = (device->write_cb)(device, buffer, bytes);

  gettimeofday(&endtime, NULL);

  device->metrics.write_requests ++;
  device->metrics.write_msecs += (size_t)(1000 * (endtime.tv_sec - starttime.tv_sec) + (endtime.tv_usec - starttime.tv_usec) / 1000);
  if (count > 0)
    device->metrics.write_bytes += (size_t)count;

  return (count);"
"  ssize_t		count;		// Bytes written this time
  size_t		total = 0;	// Bytes written in all
  bool			ok = true;	// Did all of it go out?


  gettimeofday(&starttime, NULL);

  // Keep writing until the whole buffer is out. A backend may transfer less
  // than it was asked for -- libusb bulk writes can -- and every caller here
  // treats a short write as a complete one, so the tail was dropped in
  // silence and the job stream lost bytes mid-page.
  while (total < bytes)
  {
    if ((count = (device->write_cb)(device, (const char *)buffer + total, bytes - total)) <= 0)
    {
      ok = false;
      break;
    }

    total += (size_t)count;
  }

  gettimeofday(&endtime, NULL);

  device->metrics.write_requests ++;
  device->metrics.write_msecs += (size_t)(1000 * (endtime.tv_sec - starttime.tv_sec) + (endtime.tv_usec - starttime.tv_usec) / 1000);
  device->metrics.write_bytes += total;

  return (ok ? (ssize_t)total : -1);")

sister_replace("${PAPPL_SRC}/pappl/device.c"
"    pappl_write(device, device->buffer, device->bufused);
    device->bufused = 0;"
"    // Never drop the buffer on a failed write: say so, so a truncated job
    // shows up in the log instead of only as a corrupt page.
    if (pappl_write(device, device->buffer, device->bufused) < 0)
      papplDeviceError(device, \"Unable to flush %d bytes to the device.\", (int)device->bufused);

    device->bufused = 0;")

sister_replace("${PAPPL_SRC}/pappl/device-network.c"
"  httpAddrFreeList(sock->list);
  free(sock);

  papplDeviceSetData(device, NULL);
"
"  httpAddrFreeList(sock->list);
  free(sock->host);
  free(sock);

  papplDeviceSetData(device, NULL);
")

# The final buffered write must report failure to the driver too. Keeping the
# same function name lets PAPPL's own callers ignore the result as before.
sister_replace("${PAPPL_SRC}/pappl/device.h"
"extern void\t\tpapplDeviceFlush(pappl_device_t *device) _PAPPL_PUBLIC;"
"extern bool\t\tpapplDeviceFlush(pappl_device_t *device) _PAPPL_PUBLIC;")
sister_replace("${PAPPL_SRC}/pappl/device.c"
"void
papplDeviceFlush(pappl_device_t *device)// I - Device
{
  if (device && device->bufused > 0)
  {
    // Never drop the buffer on a failed write: say so, so a truncated job
    // shows up in the log instead of only as a corrupt page.
    if (pappl_write(device, device->buffer, device->bufused) < 0)
      papplDeviceError(device, \"Unable to flush %d bytes to the device.\", (int)device->bufused);

    device->bufused = 0;
  }
}"
"bool
papplDeviceFlush(pappl_device_t *device)// I - Device
{
  bool ok = device != NULL;
  if (device && device->bufused > 0)
  {
    if (pappl_write(device, device->buffer, device->bufused) < 0)
    {
      papplDeviceError(device, \"Unable to flush %d bytes to the device.\", (int)device->bufused);
      ok = false;
    }
    device->bufused = 0;
  }
  return (ok);
}")

sister_replace("${PAPPL_SRC}/pappl/device-network.c"
"  if ((sock->snmp_fd = _papplSNMPOpen(httpAddrGetFamily(&(sock->addr->addr)))) < 0)
  {
    papplDeviceError(device, \"Unable to open SNMP socket.\");
    return (false);
  }
"
"  if ((sock->snmp_fd = _papplSNMPOpen(httpAddrGetFamily(&(sock->addr->addr)))) < 0)
  {
    papplDeviceError(device, \"Unable to open SNMP socket.\");
    goto error;
  }
")


# `modify`, `pause` and `resume` with `-u PRINTER-URI` put printer-uri in the
# printer-attributes group instead of the operation group, so the server
# answers "Unsupported printer-uri uri value" and changes nothing. The
# installers store a migrated print-style default through exactly this form,
# `modify -u ipp://localhost:8631/ipp/print/<name>`. string(REPLACE) fixes
# all three call sites.
sister_replace("${PAPPL_SRC}/pappl/mainloop-subcommands.c"
  "ippAddString(request, IPP_TAG_PRINTER, IPP_TAG_URI, \"printer-uri\", NULL, printer_uri);"
  "ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI, \"printer-uri\", NULL, printer_uri);")

# The printer's Bonjour name, which is what AirPrint shows on an iPhone, an
# iPad or another Mac: settable with Set-Printer-Attributes, so the app can
# change it without an administrator, and "" to stop announcing the printer,
# which is how the app turns AirPrint off. Upstream accepts it only on
# Create-Printer, though its own web UI already sets it, with "" for none,
# from the printer's configuration page. A DNS-SD instance name is at most 63
# bytes, and an unchanged name is left alone: re-announcing it would take the
# printer off the network for a moment, and undo a name PAPPL chose after a
# collision.
sister_replace("${PAPPL_SRC}/pappl/printer-ipp.c"
"    { \"printer-darkness-configured\",	IPP_TAG_INTEGER,	1 },
"
"    { \"printer-darkness-configured\",	IPP_TAG_INTEGER,	1 },
    { \"printer-dns-sd-name\",		IPP_TAG_NAME,		1 },
")
sister_replace("${PAPPL_SRC}/pappl/printer-ipp.c"
"  bool			do_contact = false;
"
"  bool			do_contact = false;
  const char		*dns_sd_name = NULL;
					// printer-dns-sd-name value, \"\" for none
")
sister_replace("${PAPPL_SRC}/pappl/printer-ipp.c"
"    else if (!strcmp(name, \"printer-geo-location\"))
"
"    else if (!strcmp(name, \"printer-dns-sd-name\"))
    {
      dns_sd_name = ippGetString(rattr, 0, NULL);
      if (!dns_sd_name || strlen(dns_sd_name) > 63)
        papplClientRespondIPPUnsupported(client, rattr);
    }
    else if (!strcmp(name, \"printer-geo-location\"))
")
sister_replace("${PAPPL_SRC}/pappl/printer-ipp.c"
"  if (do_contact)
    papplPrinterSetContact(printer, &contact);
"
"  if (do_contact)
    papplPrinterSetContact(printer, &contact);

  if (dns_sd_name)
  {
    char	current[256] = \"\";		// Current printer-dns-sd-name

    papplPrinterGetDNSSDName(printer, current, sizeof(current));
    if (strcmp(current, dns_sd_name))
      papplPrinterSetDNSSDName(printer, *dns_sd_name ? dns_sd_name : NULL);
  }
")
# `modify -o printer-dns-sd-name=NAME` sends it, as a name.
sister_replace("${PAPPL_SRC}/pappl/mainloop-support.c"
"    if ((value = cupsGetOption(\"printer-location\", num_options, options)) != NULL)
"
"    if ((value = cupsGetOption(\"printer-dns-sd-name\", num_options, options)) != NULL)
      ippAddString(request, IPP_TAG_PRINTER, IPP_TAG_NAME, \"printer-dns-sd-name\", NULL, value);

    if ((value = cupsGetOption(\"printer-location\", num_options, options)) != NULL)
")
# A printer announced under no name is saved as a bare "DNSSDName" line, which
# the loader reads as no value and so as no name. Upstream skips the line, and
# a printer loaded without one is announced under its IPP name: AirPrint, once
# turned off, would come back on with every restart.
sister_replace("${PAPPL_SRC}/pappl/system-loadsave.c"
"    if (printer->dns_sd_name)
      cupsFilePutConf(fp, \"DNSSDName\", printer->dns_sd_name);
"
"    if (printer->dns_sd_name)
      cupsFilePutConf(fp, \"DNSSDName\", printer->dns_sd_name);
    else
      cupsFilePuts(fp, \"DNSSDName\\n\");
")
