/* A GSettings backend for GioModuleLockTest.vala, loaded by GIO from GIO_EXTRA_MODULES.
 *
 * GIO builds the default settings backend while it holds its module lock, the lock that
 * g_vfs_get_default() also needs the first time it is called. Like dconf 51
 * (dconf_engine_profile_open() -> file_is_on_nfs() -> g_file_new_for_path(), see
 * https://gitlab.gnome.org/GNOME/dconf/-/commit/0d7ead64) and GLib's keyfile backend, this
 * backend creates a GFile while it is built. If another thread has started setting up the
 * VFS by then, it waits for the lock, this thread waits for that thread to finish the VFS,
 * and neither goes on.
 *
 * To make that order certain instead of rare, the backend first lets ilia's app-prefetch
 * thread ("ilia-apps") get as far as it can. The test makes $XDG_CONFIG_HOME/mimeapps.list,
 * which GLib opens before it reads any desktop entry, a FIFO (ILIA_MODULE_LOCK_TEST_FIFO):
 * opening it blocks the thread until this backend opens the other end. The test's only
 * desktop entry has a path as its Icon, so the thread then creates a GFile for it. The
 * backend waits until the thread has exited or has been waiting for a lock for a while, and
 * only then creates its own GFile. It marks the backend object with
 * "ilia-module-lock-test-released" when it let the thread go, so that the test does otherwise.
 */
#define G_SETTINGS_ENABLE_BACKEND
#include <gio/gio.h>
#include <gio/gsettingsbackend.h>

#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <unistd.h>

#define PREFETCH_THREAD_NAME "ilia-apps"

typedef GSettingsBackend IliaModuleLockTestBackend;
typedef GSettingsBackendClass IliaModuleLockTestBackendClass;

G_DEFINE_DYNAMIC_TYPE (IliaModuleLockTestBackend, ilia_module_lock_test_backend, G_TYPE_SETTINGS_BACKEND)

/* The id of a thread with this name, or NULL */
static gchar *
find_thread (const gchar *name)
{
  GDir *dir = g_dir_open ("/proc/self/task", 0, NULL);
  const gchar *tid;
  gchar *found = NULL;

  if (dir == NULL)
    return NULL;
  while (found == NULL && (tid = g_dir_read_name (dir)) != NULL)
    {
      gchar *path = g_build_filename ("/proc/self/task", tid, "comm", NULL);
      gchar *comm = NULL;

      if (g_file_get_contents (path, &comm, NULL, NULL) && g_strcmp0 (g_strchomp (comm), name) == 0)
        found = g_strdup (tid);
      g_free (comm);
      g_free (path);
    }
  g_dir_close (dir);
  return found;
}

/* FALSE once the thread has exited. Otherwise *blocked tells whether it sleeps in futex(),
 * that is, waits for a lock (or just sleeps where the kernel doesn't say which call) */
static gboolean
thread_state (const gchar *tid, gboolean *blocked)
{
  gchar *path = g_build_filename ("/proc/self/task", tid, "stat", NULL);
  gchar *stat = NULL;
  const gchar *end;
  gboolean alive = FALSE;

  *blocked = FALSE;
  if (g_file_get_contents (path, &stat, NULL, NULL) && (end = strrchr (stat, ')')) != NULL && end[1] == ' ')
    {
      gchar state = end[2];
      gchar *syscall_path = g_build_filename ("/proc/self/task", tid, "syscall", NULL);
      gchar *call = NULL;

      alive = state != 'Z' && state != 'X';
      if (state == 'S')
        {
          if (g_file_get_contents (syscall_path, &call, NULL, NULL) && g_ascii_isdigit (call[0]))
            {
              long nr = strtol (call, NULL, 10);
              *blocked = nr == SYS_futex;
#ifdef SYS_futex_time64
              *blocked = *blocked || nr == SYS_futex_time64;
#endif
            }
          else
            *blocked = TRUE;
        }
      g_free (call);
      g_free (syscall_path);
    }
  g_free (stat);
  g_free (path);
  return alive;
}

/* Opens and closes the FIFO once the thread is opening it, which lets the thread go on (GLib
 * reads nothing from it: it only loads regular files). FALSE if that doesn't happen within 10 s */
static gboolean
release_thread (const gchar *fifo)
{
  gint64 deadline = g_get_monotonic_time () + 10 * G_USEC_PER_SEC;
  int fd;

  while ((fd = open (fifo, O_WRONLY | O_NONBLOCK | O_CLOEXEC)) < 0)
    {
      if (errno != ENXIO || g_get_monotonic_time () > deadline)
        return FALSE;
      g_usleep (5000);
    }
  close (fd);
  return TRUE;
}

/* Until the thread has exited, or has been waiting for a lock for 100 ms; at most 10 s */
static void
wait_until_exited_or_blocked (const gchar *tid)
{
  gint64 deadline = g_get_monotonic_time () + 10 * G_USEC_PER_SEC;
  int blocked_samples = 0;
  gboolean blocked;

  while (thread_state (tid, &blocked) && blocked_samples < 10 && g_get_monotonic_time () < deadline)
    {
      blocked_samples = blocked ? blocked_samples + 1 : 0;
      g_usleep (10000);
    }
}

static void
ilia_module_lock_test_backend_init (IliaModuleLockTestBackend *self)
{
  const gchar *fifo = g_getenv ("ILIA_MODULE_LOCK_TEST_FIFO");
  gchar *tid = find_thread (PREFETCH_THREAD_NAME);
  GFile *file;

  if (fifo != NULL && tid != NULL && release_thread (fifo))
    {
      g_object_set_data (G_OBJECT (self), "ilia-module-lock-test-released", (gpointer) "yes");
      wait_until_exited_or_blocked (tid);
    }
  g_free (tid);

  /* What dconf 51 does here, with GIO's module lock held */
  file = g_file_new_for_path (g_get_user_config_dir ());
  g_object_unref (file);
}

static GVariant *
ilia_module_lock_test_backend_read (GSettingsBackend   *backend,
                                    const gchar        *key,
                                    const GVariantType *expected_type,
                                    gboolean            default_value)
{
  return NULL;
}

static void
ilia_module_lock_test_backend_class_init (IliaModuleLockTestBackendClass *class)
{
  class->read = ilia_module_lock_test_backend_read;
}

static void
ilia_module_lock_test_backend_class_finalize (IliaModuleLockTestBackendClass *class)
{
}

G_MODULE_EXPORT void
g_io_module_load (GIOModule *module)
{
  g_type_module_use (G_TYPE_MODULE (module));
  ilia_module_lock_test_backend_register_type (G_TYPE_MODULE (module));
  g_io_extension_point_implement (G_SETTINGS_BACKEND_EXTENSION_POINT_NAME,
                                  ilia_module_lock_test_backend_get_type (),
                                  "ilia-module-lock-test", 1000);
}

G_MODULE_EXPORT void
g_io_module_unload (GIOModule *module)
{
}
