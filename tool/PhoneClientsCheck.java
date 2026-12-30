package app.rp.relink;

import java.io.IOException;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

public final class PhoneClientsCheck {
    private static final CountDownLatch busy = new CountDownLatch(1);
    private static final CountDownLatch resume = new CountDownLatch(1);

    private static Socket connect(ServerSocket server, PhoneClients clients) throws IOException {
        Socket peer = new Socket(server.getInetAddress(), server.getLocalPort());
        peer.setSoTimeout(2000);
        Socket socket = server.accept();
        clients.accept(socket, channel -> {
            for (int b; (b = socket.getInputStream().read()) != -1;) {
                if (!clients.acquire()) {
                    socket.getOutputStream().write(0);
                    continue;
                }
                try {
                    if (b == 2) {
                        busy.countDown();
                        try {
                            if (!resume.await(3, TimeUnit.SECONDS)) throw new AssertionError("missing release");
                        } catch (InterruptedException e) { throw new IOException(e); }
                    }
                    socket.getOutputStream().write((int) channel);
                } finally {
                    clients.release();
                }
            }
        });
        return peer;
    }

    private static void verify(Socket socket, int expected) throws IOException {
        int answer = socket.getInputStream().read();
        if (answer != expected) throw new AssertionError(answer + " != " + expected);
    }

    public static void main(String[] args) throws Exception {
        try (var server = new ServerSocket(0, 8, InetAddress.getLoopbackAddress());
             var clients = new PhoneClients();
             var old = connect(server, clients);
             var next = connect(server, clients)) {
            long start = System.nanoTime();
            for (int i = 0; i < 100; i++) {
                next.getOutputStream().write(1);
                verify(next, 2);
            }
            long ms = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - start);
            old.getOutputStream().write(2);
            if (!busy.await(2, TimeUnit.SECONDS)) throw new AssertionError("first chat blocked");
            next.getOutputStream().write(1);
            verify(next, 0);
            resume.countDown();
            verify(old, 1);
            next.getOutputStream().write(1);
            verify(next, 2);
            clients.close();
            verify(next, -1);
            verify(old, -1);
            System.out.println("PASS: 100 requests in " + ms + " ms with first client idle, busy rejection, recovery, shutdown");
        }
    }
}
