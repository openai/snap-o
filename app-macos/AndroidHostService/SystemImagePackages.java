import com.android.prefs.AndroidLocationsSingleton;
import com.android.repository.api.Channel;
import com.android.repository.api.Checksum;
import com.android.repository.api.Downloader;
import com.android.repository.api.License;
import com.android.repository.api.ProgressIndicator;
import com.android.repository.api.ProgressIndicatorAdapter;
import com.android.repository.api.RemotePackage;
import com.android.repository.api.RepoManager;
import com.android.repository.api.SettingsController;
import com.android.repository.impl.meta.RepositoryPackages;
import com.android.repository.util.InstallerUtil;
import com.android.sdklib.repository.AndroidSdkHandler;
import com.android.sdklib.repository.installer.SdkInstallerUtil;
import com.android.sdklib.repository.legacy.LegacyDownloader;
import com.google.gson.Gson;
import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.PrintStream;
import java.net.URI;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import org.apache.commons.compress.archivers.zip.ZipFile;

// Launched in Java source-file mode against the selected SDK's own libraries.
class SystemImagePackages {
  private static final String IMAGE_PREFIX = "system-images";
  private static final String GOOGLE = "dl.google.com";
  private static final String COMPONENT = "[a-zA-Z0-9_][a-zA-Z0-9_.+-]*";
  private static final String CATALOG_ERROR = "Could not load downloadable images. Check your connection.";
  private static final String INSTALL_ERROR = "The SDK could not install the system image. Check your connection and available disk space.";
  private static final String INTERRUPTED = "The SDK found an unfinished installation. Try the download again.";
  private static final Gson json = new Gson();
  private static final PrintStream output = System.out;
  private static final BufferedReader input = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8));

  private record Image(String id, String description, boolean installed) {}
  private record Change(String id, String installedVersion, String version, String source, String archive) {}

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
      var packages = new SystemImagePackages(localOnly);
      if ("install".equals(args[0])) {
        packages.install(args[1]);
        send("installed", true);
      } else {
        packages.list(localOnly);
      }
    } catch (PackageError error) {
      send("error", error.getMessage());
    }
    System.exit(0); // SDK worker threads can outlive the request.
  }

  private static void send(String key, Object payload) {
    output.println(json.toJson(Map.of(key, payload)));
    output.flush();
  }

  private static void review(String key, Object payload) throws Exception {
    send(key, payload);
    if (!"y".equals(input.readLine())) throw new PackageError("The download was canceled.");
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

  private void install(String id) throws Exception {
    var packages = manager.getPackages();
    var image = packages.getRemotePackages().get(id);
    if (!id.startsWith(IMAGE_PREFIX + ";") || image == null) throw new PackageError("The image is unavailable. Reload the image list.");
    // The host has checked the payload. A leftover package.xml alone would cause the SDK to skip a repair.
    var local = new ArrayList<>(packages.getLocalPackages().values());
    local.removeIf(pkg -> id.equals(pkg.getPath()));
    var catalog = new RepositoryPackages(local, new ArrayList<>(packages.getRemotePackages().values()));
    var plan = InstallerUtil.computeRequiredPackages(List.of(image), catalog, loading);
    if (plan == null || !plan.contains(image)) throw new PackageError("The SDK could not find all the packages this image needs.");

    var changes = new ArrayList<Change>();
    for (var pkg : plan) changes.add(change(pkg));
    var first = changes.get(0);
    if (changes.size() > 1 || !GOOGLE.equals(first.source()) || first.archive() != null) review("packages", changes);
    reviewLicenses(plan);

    var progress = new InstallProgress();
    for (int i = 0; i < plan.size(); ++i) {
      var pkg = plan.get(i);
      var factory = SdkInstallerUtil.findBestInstallerFactory(pkg, handler);
      var downloader = new PackageDownloader(settings);
      var installer = factory.createInstaller(pkg, manager, downloader);
      var step = progress.createSubProgress((i + 1.0) / plan.size());
      if (!installer.prepare(step)) throw new PackageError(downloader.failure);
      // The SDK can resume a package extracted by an earlier install from a different site.
      if (!downloader.verified) throw new PackageError(INTERRUPTED);
      if (!installer.complete(step)) throw new PackageError(INSTALL_ERROR);
    }
  }

  private Change change(RemotePackage pkg) throws Exception {
    String id = pkg.getPath();
    if (!id.matches(COMPONENT + "(;" + COMPONENT + ")*")) throw new PackageError("The SDK returned an invalid package ID.");
    var local = manager.getPackages().getLocalPackages().get(id);
    String installed = local == null ? null : local.getVersion().toString();
    var archive = InstallerUtil.resolveCompleteArchiveUrl(pkg, loading);
    if (archive == null) throw new PackageError("The SDK could not find a download for this Mac.");
    var repository = URI.create(pkg.getSource().getUrl());
    var payload = archive.toURI();
    String source = location(repository);
    String file = location(payload);
    boolean sameHost = Objects.equals(repository.getScheme(), payload.getScheme())
        && Objects.equals(repository.getHost(), payload.getHost()) && repository.getPort() == payload.getPort();
    return new Change(id, installed, pkg.getVersion().toString(), source,
        sameHost && GOOGLE.equals(source) == GOOGLE.equals(file) ? null : file);
  }

  private static String location(URI uri) throws Exception {
    String scheme = uri.getScheme();
    if ("https".equals(scheme) && GOOGLE.equals(uri.getHost()) && (uri.getPort() == -1 || uri.getPort() == 443)
        && uri.getRawPath().startsWith("/android/repository/") && uri.getRawQuery() == null && uri.getUserInfo() == null) {
      return GOOGLE;
    }
    if (uri.getHost() == null && !"file".equals(scheme)) throw new PackageError("The SDK returned an invalid download source.");
    // Custom sites can have a password or an access token in their URL.
    return new URI(scheme, null, uri.getHost(), uri.getPort(), uri.getPath(), null, null).toASCIIString();
  }

  private void reviewLicenses(List<RemotePackage> plan) throws Exception {
    var licenses = new LinkedHashSet<License>();
    for (var pkg : plan) {
      var license = pkg.getLicense();
      if (license == null) continue;
      if (!license.getId().matches(COMPONENT) || license.getValue().isBlank()) throw new PackageError("Invalid SDK license.");
      if (!license.checkAccepted(sdk)) licenses.add(license);
    }
    for (var license : licenses) review("license", license.getValue());
    for (var license : licenses) {
      if (!license.setAccepted(sdk)) throw new PackageError("The SDK could not save the license. Check the SDK folder's permissions.");
    }
  }

  private static class PackageDownloader extends LegacyDownloader {
    boolean verified;
    String failure = INSTALL_ERROR;

    PackageDownloader(SettingsController settings) { super(settings); }

    @SuppressWarnings("deprecation") // Older SDKs predate the ZipFile builder.
    @Override public void downloadFully(URL url, Path target, Checksum checksum, ProgressIndicator progress) throws IOException {
      // BasicInstaller unpacks into this directory and would keep files from an interrupted extraction.
      if (Files.exists(target.resolveSibling("unzip"), LinkOption.NOFOLLOW_LINKS)) {
        failure = INTERRUPTED;
        throw new IOException(failure);
      }
      super.downloadFully(url, target, checksum, progress);
      failure = "The SDK could not verify the downloaded package. Try the download again.";
      // LegacyDownloader checks the catalog hash only when it reuses a cached file.
      try (var in = Files.newInputStream(target)) {
        var quiet = new ProgressIndicatorAdapter() {};
        if (checksum == null || !checksum.getValue().equalsIgnoreCase(Downloader.hash(in, Files.size(target), checksum.getType(), quiet))) {
          throw new IOException("The downloaded package does not match the catalog.");
        }
      }
      // Older SDK extractors follow paths and links outside the package.
      try (var zip = new ZipFile(Files.newByteChannel(target))) {
        var entries = zip.getEntries();
        while (entries.hasMoreElements()) {
          var entry = entries.nextElement();
          checkPath(entry.getName());
          if (entry.isUnixSymlink()) checkPath(zip.getUnixSymlink(entry));
        }
      }
      verified = true;
      failure = INSTALL_ERROR;
    }

    private static void checkPath(String value) throws IOException {
      var path = Path.of(value);
      if (path.isAbsolute()) throw new IOException("Absolute path in SDK package.");
      for (Path part : path) {
        if (part.toString().equals("..") || part.toString().equalsIgnoreCase(InstallerUtil.INSTALLER_DIR_FN)) {
          throw new IOException("Unsafe path in SDK package.");
        }
      }
    }
  }

  private static class InstallProgress extends ProgressIndicatorAdapter {
    private int percent = -1;

    @Override public double getFraction() { return Math.max(0, percent) / 100.0; }
    @Override public void setFraction(double value) {
      int next = (int) (value * 100);
      if (percent < next && next <= 100) {
        percent = next;
        send("progress", next);
      }
    }
  }

  private static class PackageError extends Exception {
    PackageError(String message) { super(message); }
  }
}
