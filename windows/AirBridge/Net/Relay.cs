using System;
using System.Collections.Generic;
using System.IO;
using System.Net.Http;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Runtime.CompilerServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace AirBridge.Net
{
    /// <summary>One room on the relay: which pipe to dial and the token that says who we are in it.</summary>
    public sealed record RelayRoom(string Name, string Role, string Token, string DataHost, int DataPort);

    /// <summary>
    /// The relay server (issue #34): the same self-hosted one the Android phones and the Mac use. A device on the
    /// relay says "I am online at this id" (Here); its paired devices ask where it is (Find); the two then meet in a
    /// byte pipe of the server, and AirBridge's own end-to-end session runs inside it unchanged.
    ///
    /// Both ends of a pipe are WebSockets: the device that announced itself (Here) answers the upgrade - that is
    /// <see cref="ServeAsync"/> - and the device that dialled asks for it - that is <see cref="DialAsync"/>. Which one
    /// dials is up to <see cref="RelayAuto"/>: the device with the smaller id is dialled, the other one waits.
    /// Nothing here is used while the switch in Settings is off.
    /// </summary>
    public static class Relay
    {
        private const int DefaultDataPort = 9443;
        private const int MaxHeaderBytes = 8192;
        private const string WsGuid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
        private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(15) };

        public static string Address { get => UiSettings.RelayAddress; set => UiSettings.RelayAddress = value; }
        public static string Key { get => UiSettings.RelayKey; set => UiSettings.RelayKey = value; }
        public static bool On { get => UiSettings.RelayOn; set => UiSettings.RelayOn = value; }

        /// <summary>"Where is this id": the guest token of a device that announced itself with <see cref="HereAsync"/>.</summary>
        public static Task<RelayRoom?> FindAsync(string id, CancellationToken ct = default) =>
            RoomAsync("/v1/find", new() { ["id"] = id }, ct);

        /// <summary>"I am online at this id": the host token of this PC's own pipe. Announcing again replaces the pipe
        /// this PC held before, so a restarted app is never locked out by its own old session.</summary>
        public static Task<RelayRoom?> HereAsync(string id, CancellationToken ct = default) =>
            RoomAsync("/v1/here", new() { ["id"] = id }, ct);

        /// <summary>
        /// "Test" in Settings › My server: is the server there, and does it take this key. The server wants the key on
        /// every call, so a wrong one comes back as 401 and is told apart from no answer. The text is what the panel shows.
        /// </summary>
        public static async Task<string> CheckAsync(CancellationToken ct = default)
        {
            string raw = Address.Trim().TrimEnd('/');
            if (raw.Length == 0) return Words.T("No answer from the server: {0}", "no address");
            try
            {
                using var req = new HttpRequestMessage(HttpMethod.Get, raw + "/v1/health");
                if (Key.Length > 0) req.Headers.TryAddWithoutValidation("X-Relay-Key", Key);
                using var res = await Http.SendAsync(req, ct).ConfigureAwait(false);
                if (res.StatusCode == System.Net.HttpStatusCode.Unauthorized) return Words.T("The key was refused");
                if (res.IsSuccessStatusCode) return Words.T("The server answers");
                return Words.T("No answer from the server: {0}", (int)res.StatusCode);
            }
            catch (Exception ex)
            {
                return Words.T("No answer from the server: {0}", ex.Message);
            }
        }

        private static async Task<RelayRoom?> RoomAsync(string path, Dictionary<string, string> body, CancellationToken ct)
        {
            string raw = Address.Trim().TrimEnd('/');
            if (raw.Length == 0) return null;
            try
            {
                using var req = new HttpRequestMessage(HttpMethod.Post, raw + path);
                req.Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json");
                if (Key.Length > 0) req.Headers.TryAddWithoutValidation("X-Relay-Key", Key);
                using var res = await Http.SendAsync(req, ct).ConfigureAwait(false);
                string text = await res.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
                if (!res.IsSuccessStatusCode) { Log.Info($"relay {path}: {(int)res.StatusCode} {text}"); return null; }
                using var doc = JsonDocument.Parse(text);
                var r = doc.RootElement;
                string token = r.TryGetProperty("token", out var t) ? t.GetString() ?? "" : "";
                if (token.Length == 0) return null;
                string host = new Uri(raw).Host;
                int port = r.TryGetProperty("data_port", out var p) && p.TryGetInt32(out var dp) && dp > 0 ? dp : DefaultDataPort;
                return new RelayRoom(
                    r.TryGetProperty("room", out var rn) ? rn.GetString() ?? "" : "",
                    r.TryGetProperty("role", out var rl) ? rl.GetString() ?? "" : "",
                    token, host, port);
            }
            catch (Exception ex) { Log.Info($"relay {path} failed: {ex.Message}"); return null; }
        }

        /// <summary>
        /// Opens the pipe: a plain TCP socket that says `ABR1 &lt;token&gt;` and then carries a WebSocket client session.
        /// The HTTP upgrade is written by hand, because System.Net.WebSockets cannot start a WebSocket on a socket
        /// that has already spoken.
        /// </summary>
        public static async Task<WebSocket?> DialAsync(RelayRoom room, CancellationToken ct)
        {
            var tcp = new TcpClient();
            try
            {
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
                timeout.CancelAfter(TimeSpan.FromSeconds(10));
                await tcp.ConnectAsync(room.DataHost, room.DataPort, timeout.Token).ConfigureAwait(false);
                var stream = tcp.GetStream();

                // The whole of what the relay is told: which room this connection belongs to.
                var head = Encoding.UTF8.GetBytes("ABR1 " + room.Token + "\n");
                await stream.WriteAsync(head, timeout.Token).ConfigureAwait(false);

                string wsKey = Convert.ToBase64String(RandomNumberGenerator.GetBytes(16));
                string req = $"GET {Protocol.Path} HTTP/1.1\r\n" +
                             $"Host: {room.DataHost}:{room.DataPort}\r\n" +
                             "Upgrade: websocket\r\n" +
                             "Connection: Upgrade\r\n" +
                             $"Sec-WebSocket-Key: {wsKey}\r\n" +
                             "Sec-WebSocket-Version: 13\r\n\r\n";
                await stream.WriteAsync(Encoding.UTF8.GetBytes(req), timeout.Token).ConfigureAwait(false);
                await stream.FlushAsync(timeout.Token).ConfigureAwait(false);

                // Read the answer headers one byte at a time: anything read further would already be a WebSocket
                // frame and would be lost for the session.
                var sb = new StringBuilder();
                var one = new byte[1];
                while (!sb.ToString().EndsWith("\r\n\r\n", StringComparison.Ordinal))
                {
                    int n = await stream.ReadAsync(one, timeout.Token).ConfigureAwait(false);
                    if (n == 0) { tcp.Dispose(); return null; }
                    sb.Append((char)one[0]);
                    if (sb.Length > 8192) { tcp.Dispose(); return null; }
                }
                if (!sb.ToString().StartsWith("HTTP/1.1 101", StringComparison.Ordinal))
                {
                    Log.Info("relay pipe: the upgrade was refused: " + sb.ToString().Split('\n')[0].Trim());
                    tcp.Dispose();
                    return null;
                }

                return WebSocket.CreateFromStream(stream, new WebSocketCreationOptions
                {
                    IsServer = false,
                    KeepAliveInterval = TimeSpan.FromSeconds(30),
                });
            }
            catch (Exception ex)
            {
                Log.Info($"relay pipe to {room.DataHost}:{room.DataPort} failed: {ex.Message}");
                tcp.Dispose();
                return null;
            }
        }

        /// <summary>
        /// The other end of <see cref="DialAsync"/>: this PC holds the pipe of the id it announced (<see cref="HereAsync"/>)
        /// and answers the device that dials it. Same `ABR1 &lt;token&gt;` line, then a WebSocket server session, so the
        /// handshake and the session above it are the ones of a local connection: the device is paired, its stored key is
        /// what authenticates it, and no digits are compared.
        ///
        /// The relay parks this connection until the other device turns up, so there is no timeout on waiting for its
        /// upgrade: <paramref name="ct"/> ends the wait (the switch went off, the app is closing). Null when the pipe
        /// could not be opened at all - the caller announces again.
        /// </summary>
        public static async Task<WebSocket?> ServeAsync(RelayRoom room, CancellationToken ct)
        {
            var tcp = new TcpClient();
            try
            {
                using (var connect = CancellationTokenSource.CreateLinkedTokenSource(ct))
                {
                    connect.CancelAfter(TimeSpan.FromSeconds(10));
                    await tcp.ConnectAsync(room.DataHost, room.DataPort, connect.Token).ConfigureAwait(false);
                    tcp.NoDelay = true;
                    var s = tcp.GetStream();
                    await s.WriteAsync(Encoding.UTF8.GetBytes("ABR1 " + room.Token + "\n"), connect.Token).ConfigureAwait(false);
                    await s.FlushAsync(connect.Token).ConfigureAwait(false);
                }

                var stream = tcp.GetStream();
                string? head = await ReadHeadAsync(stream, ct).ConfigureAwait(false);
                if (head == null) { tcp.Dispose(); return null; }

                // Whichever device dialled this id speaks first: the WebSocket upgrade, answered the way Server does.
                string? key = null;
                foreach (var line in head.Split("\r\n"))
                {
                    int c = line.IndexOf(':');
                    if (c > 0 && line[..c].Trim().Equals("Sec-WebSocket-Key", StringComparison.OrdinalIgnoreCase))
                        key = line[(c + 1)..].Trim();
                }
                if (string.IsNullOrEmpty(key)) { tcp.Dispose(); return null; }

                string accept = Convert.ToBase64String(SHA1.HashData(Encoding.ASCII.GetBytes(key + WsGuid)));
                string response = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n" +
                                  $"Sec-WebSocket-Accept: {accept}\r\n\r\n";
                byte[] resp = Encoding.ASCII.GetBytes(response);
                await stream.WriteAsync(resp, ct).ConfigureAwait(false);
                await stream.FlushAsync(ct).ConfigureAwait(false);

                return WebSocket.CreateFromStream(stream, new WebSocketCreationOptions
                {
                    IsServer = true,
                    KeepAliveInterval = TimeSpan.FromSeconds(30),
                });
            }
            catch (Exception ex)
            {
                Log.Info($"relay host pipe to {room.DataHost}:{room.DataPort} failed: {ex.Message}");
                tcp.Dispose();
                return null;
            }
        }

        /// <summary>Reads the HTTP request head byte by byte (the other side sends nothing else before our 101).</summary>
        private static async Task<string?> ReadHeadAsync(Stream s, CancellationToken ct)
        {
            var buf = new byte[MaxHeaderBytes];
            int n = 0;
            while (n < buf.Length)
            {
                int r = await s.ReadAsync(buf.AsMemory(n, 1), ct).ConfigureAwait(false);
                if (r == 0) return null;
                n++;
                if (n >= 4 && buf[n - 4] == '\r' && buf[n - 3] == '\n' && buf[n - 2] == '\r' && buf[n - 1] == '\n')
                    return Encoding.ASCII.GetString(buf, 0, n - 4);
            }
            return null;
        }
    }

    /// <summary>
    /// "Through my server": while the switch is on, this PC says it is online at its own id (<see cref="Relay.HereAsync"/>)
    /// and holds that pipe for the device that dials it, and every 20 seconds it dials the paired devices it is the one to
    /// dial: only the device with the smaller id is dialled, so the two never dial each other at once (the same rule the
    /// Mac and the Linux app follow). Devices that announce themselves on this network right now are left to the local
    /// network. Nothing runs while the switch is off.
    /// </summary>
    public static class RelayAuto
    {
        private static Timer? _timer;
        private static int _busy;
        private static CancellationTokenSource? _hostCts;
        private static Task? _hostTask;

        /// <summary>Called at startup (see <see cref="RelayBoot"/>) and whenever the switch or its server changes.</summary>
        public static void Restart()
        {
            _timer?.Dispose();
            _timer = null;
            StopHost();
            if (!Relay.On) return;
            // A short delay first: at startup the network half is created a moment after the settings are read.
            _timer = new Timer(_ => _ = TickAsync(), null, TimeSpan.FromSeconds(3), TimeSpan.FromSeconds(20));
        }

        private static void StopHost()
        {
            try { _hostCts?.Cancel(); } catch { }
            _hostCts = null;
            _hostTask = null;
        }

        private static async Task TickAsync()
        {
            if (!Relay.On) return;
            var svc = AirBridge.App.Peers;
            if (svc == null) return;
            if (Interlocked.Exchange(ref _busy, 1) == 1) return;
            try
            {
                await EnsureHostAsync(svc).ConfigureAwait(false);

                foreach (var p in svc.Store.All())
                {
                    if (p.PausedBy != null) continue;                    // the user disconnected it: wait for Connect
                    if (svc.HasReadySession(p.Id)) continue;
                    // Only the device with the smaller id is dialled: the other one dials us through the pipe held above.
                    if (string.CompareOrdinal(p.Id, svc.Identity.Id) >= 0) continue;
                    // Announces itself on this network right now: the local network is the road, not the server.
                    if (svc.Discovery.Find(p.Id) != null) continue;
                    var room = await Relay.FindAsync(p.Id).ConfigureAwait(false);
                    if (room == null) continue;
                    if (svc.HasReadySession(p.Id)) continue;
                    var ws = await Relay.DialAsync(room, CancellationToken.None).ConfigureAwait(false);
                    if (ws == null) continue;
                    var s = new Session(ws, SessionRole.Outbound, svc, room.DataHost, room.DataPort,
                                        new OutboundIntent { ExpectedPeerId = p.Id });
                    svc.RunSession(s);
                }
            }
            catch (Exception ex) { Log.Warn($"relay tick: {ex.Message}"); }
            finally { Interlocked.Exchange(ref _busy, 0); }
        }

        /// <summary>
        /// This PC's own pipe on the relay, held while the switch is on: "I am online at this id", then whoever dials that
        /// id arrives on it (its stored key authenticates the session: the relay only carries the bytes). The task stays
        /// alive for as long as that pipe does, so the room is never announced a second time under a running session; a
        /// pipe that died - the relay restarted, the network changed - is no pipe at all, and the next tick announces again.
        /// </summary>
        private static async Task EnsureHostAsync(PeerService svc)
        {
            if (_hostTask != null && !_hostTask.IsCompleted) return;
            StopHost();
            var room = await Relay.HereAsync(svc.Identity.Id).ConfigureAwait(false);
            if (room == null) return;
            var cts = new CancellationTokenSource();
            _hostCts = cts;
            _hostTask = Task.Run(async () =>
            {
                try
                {
                    var ws = await Relay.ServeAsync(room, cts.Token).ConfigureAwait(false);
                    if (ws == null) return;
                    if (!svc.TryReservePendingSlot()) { ws.Dispose(); return; }
                    svc.RunInbound(ws, room.DataHost, room.DataPort, ws);
                    // One pipe carries one session: wait here until that session is over.
                    while (ws.State is WebSocketState.Open or WebSocketState.CloseSent or WebSocketState.CloseReceived)
                        await Task.Delay(1000, cts.Token).ConfigureAwait(false);
                }
                catch (OperationCanceledException) { }
                catch (Exception ex) { Log.Warn($"relay host pipe: {ex.Message}"); }
            }, cts.Token);
        }
    }

    /// <summary>Wires the switch up at startup without touching the big files: the module initialiser runs once, when
    /// this assembly is loaded, and "through my server" restarts itself whenever the setting changes.</summary>
    internal static class RelayBoot
    {
        [ModuleInitializer]
        internal static void Init()
        {
            UiSettings.RelayChanged += RelayAuto.Restart;
            RelayAuto.Restart();
        }
    }
}
