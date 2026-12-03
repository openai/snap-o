import com.android.prefs.AndroidLocationsSingleton;
import com.android.repository.api.Channel;
import com.android.repository.api.ProgressIndicator;
import com.android.repository.api.ProgressIndicatorAdapter;
import com.android.repository.api.RepoManager;
import com.android.repository.api.SettingsController;
import com.android.sdklib.repository.AndroidSdkHandler;
import com.android.sdklib.repository.legacy.LegacyDownloader;
import com.google.gson.Gson;
import java.io.PrintStream;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Map;

// Launched in Java source-file mode against the selected SDK's own libraries.
class SystemImagePackages {
  private static final String IMAGE_PREFIX = "system-images";
  private static final String CATALOG_ERROR = "Could not load downloadable images. Check your connection.";
  private static final String INTERRUPTED = "The SDK found an unfinished installation. Try the download again.";
  private static final Gson json = new Gson();
  private static final PrintStream output = System.out;

  private record Image(String id, String description, boolean installed) {}

  private final SettingsController settings = new SettingsController() {
    public Channel getChannel() { return Channel.create(0); }
    public boolean getForceHttp() { return false; }
    public void setForceHttp(boolean enabled) {}
    // Older tools also ask whether to use incremental patches.
    public boolean getDisableSdkPatches() { return true; }
    public void setDisableSdkPatches(boolean disabled) {}
  };
  private final ProgressIndicator loading = new ProgressIndicatorAdapter() {};
  private final Path sdk = Path.of(System.getenv("ANDROID_HOME"));
  private final AndroidSdkHandler handler = AndroidSdkHandler.getInstance(AndroidLocationsSingleton.INSTANCE, sdk);
  private final RepoManager manager;

  private SystemImagePackages(boolean localOnly) throws ReflectiveOperationException {
    // getSdkManager became getRepoManager in newer Command-line Tools.
    java.lang.reflect.Method method;
    try {
      method = AndroidSdkHandler.class.getMethod("getRepoManager", ProgressIndicator.class);
    } catch (NoSuchMethodException e) {
      method = AndroidSdkHandler.class.getMethod("getSdkManager", ProgressIndicator.class);
    }
    manager = (RepoManager) method.invoke(handler, loading);
    manager.loadSynchronously(0, loading, localOnly ? null : new LegacyDownloader(settings), localOnly ? null : settings);
  }

  public static void main(String[] args) throws Exception {
    // Only our JSON messages belong on stdout, including when a repository reports a warning.
    System.setOut(System.err);
    try {
      boolean localOnly = "installed".equals(args[0]);
      new SystemImagePackages(localOnly).list(localOnly);
    } catch (PackageError error) {
      send("error", error.getMessage());
    }
    System.exit(0); // SDK worker threads can outlive the request.
  }

  private static void send(String key, Object payload) {
    output.println(json.toJson(Map.of(key, payload)));
    output.flush();
  }

  private void list(boolean localOnly) throws PackageError {
    var catalog = manager.getPackages();
    var images = new ArrayList<Image>();
    for (var pkg : catalog.getLocalPackagesForPrefix(IMAGE_PREFIX)) {
      images.add(new Image(pkg.getPath(), pkg.getDisplayName(), true));
    }
    if (!localOnly) {
      var available = catalog.getRemotePackagesForPrefix(IMAGE_PREFIX);
      if (available.isEmpty()) throw new PackageError(CATALOG_ERROR);
      for (var pkg : available) {
        images.add(new Image(pkg.getPath(), pkg.getDisplayName(), false));
      }
    }
    send("images", images);
  }

  private static class PackageError extends Exception {
    PackageError(String message) { super(message); }
  }
}
