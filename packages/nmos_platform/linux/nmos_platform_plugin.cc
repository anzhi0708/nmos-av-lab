#include "include/nmos_platform/nmos_platform_plugin.h"

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include <string>

#define NMOS_PLATFORM_PLUGIN(obj) \
  (G_TYPE_CHECK_INSTANCE_CAST((obj), nmos_platform_plugin_get_type(), \
                              NmosPlatformPlugin))

struct _NmosPlatformPlugin {
  GObject parent_instance;
  FlMethodChannel* channel;
};

G_DEFINE_TYPE(NmosPlatformPlugin, nmos_platform_plugin, g_object_get_type())

static void nmos_platform_plugin_dispose(GObject* object) {
  NmosPlatformPlugin* self = NMOS_PLATFORM_PLUGIN(object);
  if (self->channel != nullptr) {
    g_object_unref(self->channel);
    self->channel = nullptr;
  }
  G_OBJECT_CLASS(nmos_platform_plugin_parent_class)->dispose(object);
}

static void handle_method_call(FlMethodChannel* channel,
                               FlMethodCall* method_call,
                               gpointer user_data) {
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlValue) result = nullptr;
  if (g_strcmp0(method, "setMulticastLock") == 0 ||
      g_strcmp0(method, "setKeepScreenOn") == 0) {
    result = fl_value_new_bool(FALSE);
  } else if (g_strcmp0(method, "getAndroidSdkInt") == 0) {
    result = fl_value_new_int(0);
  } else if (g_strcmp0(method, "getPlatformVersion") == 0) {
    result = fl_value_new_string("Linux");
  } else {
    fl_method_call_respond_not_implemented(method_call, nullptr);
    return;
  }
  fl_method_call_respond_success(method_call, result, nullptr);
}

static void nmos_platform_plugin_class_init(NmosPlatformPluginClass* klass) {
  G_OBJECT_CLASS(klass)->dispose = nmos_platform_plugin_dispose;
}

static void nmos_platform_plugin_init(NmosPlatformPlugin* self) {
  self->channel = nullptr;
}

void nmos_platform_plugin_register_with_registrar(FlPluginRegistrar* registrar) {
  NmosPlatformPlugin* plugin = NMOS_PLATFORM_PLUGIN(
      g_object_new(nmos_platform_plugin_get_type(), nullptr));

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  plugin->channel = fl_method_channel_new(
      fl_plugin_registrar_get_messenger(registrar),
      "com.nmoslab.nmos_platform/methods", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      plugin->channel, handle_method_call, plugin, nullptr);

  g_object_unref(plugin);
}
