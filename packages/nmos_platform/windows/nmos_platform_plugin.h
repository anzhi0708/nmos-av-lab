#ifndef FLUTTER_PLUGIN_NMOS_PLATFORM_PLUGIN_H_
#define FLUTTER_PLUGIN_NMOS_PLATFORM_PLUGIN_H_

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>

#include <memory>

namespace nmos_platform {

class NmosPlatformPlugin : public flutter::Plugin {
 public:
  static void RegisterWithRegistrar(flutter::PluginRegistrarWindows* registrar);

  explicit NmosPlatformPlugin(flutter::PluginRegistrarWindows* registrar);

  virtual ~NmosPlatformPlugin();

  // Disallow copy and assign.
  NmosPlatformPlugin(const NmosPlatformPlugin&) = delete;
  NmosPlatformPlugin& operator=(const NmosPlatformPlugin&) = delete;

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& method_call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
};

}  // namespace nmos_platform

#endif  // FLUTTER_PLUGIN_NMOS_PLATFORM_PLUGIN_H_
