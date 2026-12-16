#include "nmos_platform_plugin.h"

#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>

#include <memory>
#include <string>

namespace nmos_platform {

// static
void NmosPlatformPlugin::RegisterWithRegistrar(
    flutter::PluginRegistrarWindows* registrar) {
  auto plugin = std::make_unique<NmosPlatformPlugin>(registrar);
  registrar->AddPlugin(std::move(plugin));
}

NmosPlatformPlugin::NmosPlatformPlugin(
    flutter::PluginRegistrarWindows* registrar) {
  auto channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      registrar->messenger(), "com.nmoslab.nmos_platform/methods",
      &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        HandleMethodCall(call, std::move(result));
      });
}

NmosPlatformPlugin::~NmosPlatformPlugin() {}

void NmosPlatformPlugin::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& method_call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = method_call.method_name();
  if (method == "setMulticastLock") {
    // Desktop has no Wi-Fi MulticastLock; report not held.
    result->Success(flutter::EncodableValue(false));
  } else if (method == "setKeepScreenOn") {
    // Desktop keep-awake is not required in the first version.
    result->Success(flutter::EncodableValue(false));
  } else if (method == "getAndroidSdkInt") {
    result->Success(flutter::EncodableValue(0));
  } else if (method == "getPlatformVersion") {
    result->Success(flutter::EncodableValue(std::string("Windows 10+")));
  } else {
    result->NotImplemented();
  }
}

}  // namespace nmos_platform
