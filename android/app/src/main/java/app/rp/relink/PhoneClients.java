package app.rp.relink;

import java.io.Closeable;
import java.io.IOException;
import java.util.HashSet;
import java.util.Set;
import java.util.concurrent.atomic.AtomicBoolean;

final class PhoneClients implements AutoCloseable {
    interface Reader {
        void read(long channel) throws IOException;
    }

    private final Set<Closeable> clients = new HashSet<>();
    private final AtomicBoolean active = new AtomicBoolean();
    private long sequence;
    private volatile boolean closed;

    // DSH keeps one connection per agent. Only a live request occupies the display.
    synchronized void accept(Closeable socket, Reader reader) throws IOException {
        if (closed) {
            socket.close();
            return;
        }
        long channel = ++sequence;
        clients.add(socket);
        Thread thread = new Thread(() -> {
            try (Closeable client = socket) {
                reader.read(channel);
            } catch (IOException | IllegalArgumentException | IllegalStateException ignored) {
                // A disposed chat must not bring down the remaining readers.
            } finally {
                synchronized (PhoneClients.this) { clients.remove(socket); }
            }
        }, "relink-cua-" + channel);
        thread.setDaemon(true);
        thread.start();
    }

    boolean acquire() { return !closed && active.compareAndSet(false, true); }
    void release() { active.set(false); }

    @Override public void close() {
        Closeable[] pending;
        synchronized (this) {
            closed = true;
            pending = clients.toArray(new Closeable[0]);
            clients.clear();
        }
        for (Closeable socket : pending) {
            try { socket.close(); } catch (IOException ignored) {}
        }
    }
}
