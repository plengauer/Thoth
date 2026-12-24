// A tiny helper that prints all system properties of the java runtime.
// The java instrumentation runs it to learn about the version before deciding what to inject.

// The class is started by its plain name from the class path
@SuppressWarnings("PMD.NoPackage")
public final class SystemPropertiesPrinter {
    private SystemPropertiesPrinter() {
    }

    public static void main(String[] args) {
        System.getProperties().list(System.out);
    }
}
