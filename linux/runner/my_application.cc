#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"

G_GNUC_BEGIN_IGNORE_DEPRECATIONS

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  GtkStatusIcon* tray_icon;
  GtkWidget* tray_menu;
  GtkWidget* tray_show_item;
  GtkWidget* tray_quit_item;
  gchar* tray_show_label;
  gchar* tray_quit_label;
  gboolean tray_enabled;
  gboolean tray_available;
  gboolean tray_embedded;
  FlMethodChannel* tray_channel;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static gboolean tray_hides_window(MyApplication* self) {
  return self->tray_enabled && self->tray_available &&
         self->tray_icon != nullptr && self->tray_embedded &&
         self->window != nullptr;
}

static void disable_tray(MyApplication* self) {
  self->tray_enabled = FALSE;
  self->tray_available = FALSE;
  self->tray_embedded = FALSE;
  if (self->tray_icon != nullptr) {
    g_signal_handlers_disconnect_by_data(self->tray_icon, self);
    gtk_status_icon_set_visible(self->tray_icon, FALSE);
    g_object_unref(self->tray_icon);
    self->tray_icon = nullptr;
  }
  if (self->tray_menu != nullptr) {
    gtk_widget_destroy(self->tray_menu);
    g_object_unref(self->tray_menu);
    self->tray_menu = nullptr;
    self->tray_show_item = nullptr;
    self->tray_quit_item = nullptr;
  }
}

static void show_main_window(MyApplication* self) {
  if (self->window == nullptr) return;
  gtk_widget_show(GTK_WIDGET(self->window));
  gtk_window_deiconify(self->window);
  gtk_window_present(self->window);
}

static gboolean quit_from_tray_cb(gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  disable_tray(self);
  g_application_quit(G_APPLICATION(self));
  return G_SOURCE_REMOVE;
}

static void quit_from_tray(MyApplication* self) {
  g_idle_add(quit_from_tray_cb, self);
}

static gboolean on_window_delete(GtkWidget* widget, GdkEvent* event,
                                 MyApplication* self) {
  (void)event;
  if (tray_hides_window(self)) {
    gtk_widget_hide(widget);
    return TRUE;
  }
  return FALSE;
}

static gboolean on_window_state(GtkWidget* widget, GdkEventWindowState* event,
                                MyApplication* self) {
  if ((event->changed_mask & GDK_WINDOW_STATE_ICONIFIED) &&
      (event->new_window_state & GDK_WINDOW_STATE_ICONIFIED) &&
      tray_hides_window(self)) {
    gtk_widget_hide(widget);
    gtk_window_deiconify(GTK_WINDOW(widget));
  }
  return FALSE;
}

static void on_window_destroy(GtkWidget* widget, MyApplication* self) {
  if (self->window == GTK_WINDOW(widget)) {
    self->window = nullptr;
  }
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

static void update_tray_labels(MyApplication* self) {
  if (self->tray_show_item != nullptr) {
    gtk_menu_item_set_label(
        GTK_MENU_ITEM(self->tray_show_item),
        self->tray_show_label != nullptr ? self->tray_show_label
                                         : "Show Obtainium Nexus");
  }
  if (self->tray_quit_item != nullptr) {
    gtk_menu_item_set_label(
        GTK_MENU_ITEM(self->tray_quit_item),
        self->tray_quit_label != nullptr ? self->tray_quit_label
                                         : "Quit Obtainium Nexus");
  }
}

static void on_tray_activate(GtkStatusIcon* icon, MyApplication* self) {
  (void)icon;
  show_main_window(self);
}

static void on_tray_show_clicked(GtkMenuItem* item, MyApplication* self) {
  (void)item;
  show_main_window(self);
}

static void on_tray_quit_clicked(GtkMenuItem* item, MyApplication* self) {
  (void)item;
  quit_from_tray(self);
}

static void on_tray_popup_menu(GtkStatusIcon* icon, guint button,
                               guint activate_time, MyApplication* self) {
  (void)icon;
  (void)button;
  (void)activate_time;
  if (self->tray_menu == nullptr) return;
  gtk_menu_popup_at_pointer(GTK_MENU(self->tray_menu), nullptr);
}

static void on_tray_embedded_changed(GObject* object, GParamSpec* pspec,
                                     MyApplication* self) {
  (void)pspec;
  if (GTK_IS_STATUS_ICON(object)) {
    self->tray_embedded = gtk_status_icon_is_embedded(
        GTK_STATUS_ICON(object));
  }
}

static gboolean enable_tray(MyApplication* self) {
  if (self->tray_icon != nullptr) {
    update_tray_labels(self);
    self->tray_enabled = TRUE;
    self->tray_available = TRUE;
    self->tray_embedded = gtk_status_icon_is_embedded(self->tray_icon);
    return TRUE;
  }
  GtkStatusIcon* icon = nullptr;
  g_autofree gchar* exe_path = g_file_read_link("/proc/self/exe", nullptr);
  if (exe_path != nullptr) {
    g_autofree gchar* exe_dir = g_path_get_dirname(exe_path);
    g_autofree gchar* icon_path = g_build_filename(
        exe_dir, "data", "flutter_assets", "assets", "graphics", "icon.png",
        nullptr);
    if (g_file_test(icon_path, G_FILE_TEST_IS_REGULAR)) {
      icon = gtk_status_icon_new_from_file(icon_path);
    }
  }
  if (icon == nullptr) {
    icon = gtk_status_icon_new_from_icon_name(APPLICATION_ID);
  }
  if (icon == nullptr) return FALSE;
  self->tray_icon = icon;
  gtk_status_icon_set_tooltip_text(icon, "Obtainium Nexus");
  GtkWidget* menu = gtk_menu_new();
  g_object_ref_sink(menu);
  GtkWidget* show_item = gtk_menu_item_new_with_label(
      self->tray_show_label != nullptr ? self->tray_show_label
                                      : "Show Obtainium Nexus");
  GtkWidget* quit_item = gtk_menu_item_new_with_label(
      self->tray_quit_label != nullptr ? self->tray_quit_label
                                      : "Quit Obtainium Nexus");
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), show_item);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), quit_item);
  gtk_widget_show_all(menu);
  self->tray_menu = menu;
  self->tray_show_item = show_item;
  self->tray_quit_item = quit_item;
  g_signal_connect(icon, "activate", G_CALLBACK(on_tray_activate), self);
  g_signal_connect(icon, "popup-menu", G_CALLBACK(on_tray_popup_menu), self);
  g_signal_connect(icon, "notify::embedded",
                   G_CALLBACK(on_tray_embedded_changed), self);
  g_signal_connect(show_item, "activate", G_CALLBACK(on_tray_show_clicked),
                   self);
  g_signal_connect(quit_item, "activate", G_CALLBACK(on_tray_quit_clicked),
                   self);
  gtk_status_icon_set_visible(icon, TRUE);
  self->tray_enabled = TRUE;
  self->tray_available = TRUE;
  self->tray_embedded = gtk_status_icon_is_embedded(icon);
  return TRUE;
}

G_GNUC_END_IGNORE_DEPRECATIONS

static void tray_method_call_cb(FlMethodChannel* channel,
                                FlMethodCall* method_call, gpointer user_data) {
  (void)channel;
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  if (g_strcmp0(method, "setEnabled") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
      fl_method_call_respond_error(method_call, "bad_args",
                                   "setEnabled expects an argument map",
                                   nullptr, nullptr);
      return;
    }
    FlValue* enabled_value = fl_value_lookup_string(args, "enabled");
    if (enabled_value == nullptr ||
        fl_value_get_type(enabled_value) != FL_VALUE_TYPE_BOOL) {
      fl_method_call_respond_error(method_call, "bad_args",
                                   "setEnabled expects an enabled boolean",
                                   nullptr, nullptr);
      return;
    }
    FlValue* show_value = fl_value_lookup_string(args, "showLabel");
    if (show_value != nullptr &&
        fl_value_get_type(show_value) == FL_VALUE_TYPE_STRING) {
      g_free(self->tray_show_label);
      self->tray_show_label = g_strdup(fl_value_get_string(show_value));
    }
    FlValue* quit_value = fl_value_lookup_string(args, "quitLabel");
    if (quit_value != nullptr &&
        fl_value_get_type(quit_value) == FL_VALUE_TYPE_STRING) {
      g_free(self->tray_quit_label);
      self->tray_quit_label = g_strdup(fl_value_get_string(quit_value));
    }
    if (fl_value_get_bool(enabled_value)) {
      gboolean available = enable_tray(self);
      fl_method_call_respond_success(method_call,
                                     fl_value_new_bool(available), nullptr);
    } else {
      disable_tray(self);
      fl_method_call_respond_success(method_call, fl_value_new_bool(TRUE),
                                     nullptr);
    }
  } else if (g_strcmp0(method, "showWindow") == 0) {
    show_main_window(self);
    fl_method_call_respond_success(method_call, fl_value_new_bool(TRUE),
                                   nullptr);
  } else {
    fl_method_call_respond_not_implemented(method_call, nullptr);
  }
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;
  gtk_window_set_default_size(window, 1280, 800);
  GdkGeometry geometry;
  geometry.min_width = 800;
  geometry.min_height = 600;
  gtk_window_set_geometry_hints(window, nullptr, &geometry, GDK_HINT_MIN_SIZE);

  // If you want to use a header bar, uncomment the following lines.
  // Header bars are commonly used in GNOME based desktop environments and
  // allow additional widgets to be added to the title bar.
  // See https://docs.gtk.org/gtk3/class.HeaderBar.html
  // GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  // gtk_widget_show(GTK_WIDGET(header_bar));
  // gtk_header_bar_set_show_close_button(header_bar, TRUE);
  // gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  gtk_window_set_title(window, "Obtainium Nexus");

  g_signal_connect(window, "delete-event", G_CALLBACK(on_window_delete), self);
  g_signal_connect(window, "window-state-event", G_CALLBACK(on_window_state),
                   self);
  g_signal_connect(window, "destroy", G_CALLBACK(on_window_destroy), self);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  FlEngine* engine = fl_view_get_engine(view);
  if (engine != nullptr) {
    g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
    self->tray_channel = fl_method_channel_new(
        fl_engine_get_binary_messenger(engine),
        "io.github.shido275.obtainiumnexus/desktop_tray",
        FL_METHOD_CODEC(codec));
    fl_method_channel_set_method_call_handler(
        self->tray_channel, tray_method_call_cb, self, nullptr);
  }

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  if (self->tray_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->tray_channel, nullptr,
                                              nullptr, nullptr);
    g_clear_object(&self->tray_channel);
  }
  disable_tray(self);
  g_clear_pointer(&self->tray_show_label, g_free);
  g_clear_pointer(&self->tray_quit_label, g_free);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
