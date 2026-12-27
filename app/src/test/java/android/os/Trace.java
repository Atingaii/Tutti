package android.os;

/** Compose instruments the JVM composition too. Check pairing without a device trace buffer. */
public final class Trace {
    private static final ThreadLocal<Integer> depth = ThreadLocal.withInitial(() -> 0);

    private Trace() {}

    public static void beginSection(String name) {
        if (name == null) throw new IllegalArgumentException("Missing trace name");
        depth.set(depth.get() + 1);
    }

    public static void endSection() {
        int current = depth.get();
        if (current == 0) throw new IllegalStateException("Unmatched endSection");
        if (current == 1) depth.remove();
        else depth.set(current - 1);
    }
}
