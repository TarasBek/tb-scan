package at.tbtransport.tbscan;

/** Міст до нативного драйвера SANE (libtbscan.so). */
public final class NativeScanner {
    static { System.loadLibrary("tbscan"); }

    private NativeScanner() {}

    /**
     * Сканує одну сторінку у файл PNM.
     * @return null, якщо все добре, інакше текст помилки
     */
    public static native String scan(int usbFd, String outPath, int dpi, boolean color,
                                     String configDir, String homeDir, String logPath);
}
