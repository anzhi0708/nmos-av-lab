#include "include/nmos_platform/nmos_platform_plugin_c_api.h"

#include <flutter/plugin_registrar_windows.h>

#include "nmos_platform_plugin.h"

void NmosPlatformPluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  nmos_platform::NmosPlatformPlugin::RegisterWithRegistrar(
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar));
}
