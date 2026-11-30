#include "utils.h"

#include <winsock2.h>
#include <ws2tcpip.h>
#include <iphlpapi.h>
#include <flutter_windows.h>
#include <io.h>
#include <stdio.h>
#include <windows.h>

#include <iostream>

void CreateAndAttachConsole() {
  if (::AllocConsole()) {
    FILE *unused;
    if (freopen_s(&unused, "CONOUT$", "w", stdout)) {
      _dup2(_fileno(stdout), 1);
    }
    if (freopen_s(&unused, "CONOUT$", "w", stderr)) {
      _dup2(_fileno(stdout), 2);
    }
    std::ios::sync_with_stdio();
    FlutterDesktopResyncOutputStreams();
  }
}

std::vector<std::string> GetCommandLineArguments() {
  // Convert the UTF-16 command line arguments to UTF-8 for the Engine to use.
  int argc;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) {
    return std::vector<std::string>();
  }

  std::vector<std::string> command_line_arguments;

  // Skip the first argument as it's the binary name.
  for (int i = 1; i < argc; i++) {
    command_line_arguments.push_back(Utf8FromUtf16(argv[i]));
  }

  ::LocalFree(argv);

  return command_line_arguments;
}

std::string Utf8FromUtf16(const wchar_t* utf16_string) {
  if (utf16_string == nullptr) {
    return std::string();
  }
  // First, find the length of the string with a safe upper bound (CWE-126).
  // UNICODE_STRING_MAX_CHARS (32767) is the maximum length of a UNICODE_STRING.
  int input_length = static_cast<int>(wcsnlen(utf16_string, UNICODE_STRING_MAX_CHARS));
  // Now use that bounded length to determine the required buffer size.
  // When an explicit length is passed, WideCharToMultiByte does not include
  // the null terminator in its returned size.
  int target_length = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, utf16_string,
      input_length, nullptr, 0, nullptr, nullptr);
  std::string utf8_string;
  if (target_length == 0 || static_cast<size_t>(target_length) > utf8_string.max_size()) {
    return utf8_string;
  }
  utf8_string.resize(target_length);
  int converted_length = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, utf16_string,
      input_length, utf8_string.data(), target_length, nullptr, nullptr);
  if (converted_length == 0) {
    return std::string();
  }
  return utf8_string;
}

std::string PreferredLanAddress() {
  ULONG size = 15 * 1024;
  std::vector<unsigned char> buffer(size);
  constexpr ULONG flags = GAA_FLAG_INCLUDE_GATEWAYS | GAA_FLAG_SKIP_ANYCAST |
                          GAA_FLAG_SKIP_MULTICAST | GAA_FLAG_SKIP_DNS_SERVER;
  auto* adapters = reinterpret_cast<IP_ADAPTER_ADDRESSES*>(buffer.data());
  auto status = GetAdaptersAddresses(AF_INET, flags, nullptr, adapters, &size);
  if (status == ERROR_BUFFER_OVERFLOW) {
    buffer.resize(size);
    adapters = reinterpret_cast<IP_ADAPTER_ADDRESSES*>(buffer.data());
    status = GetAdaptersAddresses(AF_INET, flags, nullptr, adapters, &size);
  }
  if (status != NO_ERROR) return {};

  // Windows orders adapters by route metric. Prefer a physical adapter with a
  // gateway, keeping a direct Ethernet or Wi-Fi link as a fallback.
  std::string direct_link;
  for (auto* adapter = adapters; adapter; adapter = adapter->Next) {
    if (adapter->OperStatus != IfOperStatusUp ||
        (adapter->IfType != IF_TYPE_ETHERNET_CSMACD &&
         adapter->IfType != IF_TYPE_IEEE80211)) continue;
    MIB_IF_ROW2 link = {};
    link.InterfaceLuid = adapter->Luid;
    if (GetIfEntry2(&link) != NO_ERROR ||
        !link.InterfaceAndOperStatusFlags.HardwareInterface) continue;
    bool has_gateway = false;
    for (auto* gateway = adapter->FirstGatewayAddress; gateway; gateway = gateway->Next) {
      if (gateway->Address.lpSockaddr->sa_family == AF_INET) has_gateway = true;
    }
    for (auto* address = adapter->FirstUnicastAddress; address; address = address->Next) {
      if (address->DadState != IpDadStatePreferred ||
          address->Address.lpSockaddr->sa_family != AF_INET) continue;
      const auto* ipv4 = reinterpret_cast<sockaddr_in*>(address->Address.lpSockaddr);
      char text[INET_ADDRSTRLEN] = {};
      if (!InetNtopA(AF_INET, &ipv4->sin_addr, text, sizeof(text))) continue;
      const std::string value(text);
      if (value.rfind("169.254.", 0) == 0) continue;
      if (has_gateway) return value;
      if (direct_link.empty()) direct_link = value;
    }
  }
  return direct_link;
}
