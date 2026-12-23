using System;
using System.Collections.Generic;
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
    /// This PC only dials: the phones and the Mac are the ones that hold a pipe open (a WebSocket server), the
    /// Windows app is a client. Nothing here is used while the switch in Settings is off.
    /// </summary>
    public static class Relay
    {
        private const int DefaultDataPort = 9443;
        private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(15) };

        public static string Address { get => UiSettings.RelayAddress; set => UiSettings.RelayAddress = value; }
        public static string Key { get => UiSettings.RelayKey; set => UiSettings.RelayKey = value; }
        public static bool On { get => UiSettings.RelayOn; set => UiSettings.RelayOn = value; }

        /// <summary>"Where is this id": the guest token of a device that announced itself with <see cref="HereAsync"/>.</summary>
        public static Task<RelayRoom?> FindAsync(string id, CancellationToken ct = default) =>
            RoomAsync("/v1/find", new() { ["id"] = id }, ct);

        /// <summary>"I am online at this id" - not used by this PC, kept for completeness.</summary>
        public static Task<RelayRoom?> HereAsync(string id, CancellationToken ct = default) =>
            RoomAsync("/v1/here", new() { ["id"] = id }, ct);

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
    }

    /// <summary>
    /// "Through my server": every 20 seconds, for each paired device that is not connected and not on this network,
    /// ask the relay where it is and dial into its pipe. Nothing runs while the switch is off.
    /// </summary>
    public static class RelayAuto
    {
        private static Timer? _timer;
        private static int _busy;

        /// <summary>Called at startup (see <see cref="RelayBoot"/>) and whenever the switch or its server changes.</summary>
        public static void Restart()
        {
            _timer?.Dispose();
            _timer = null;
            if (!Relay.On) return;
            // A short delay first: at startup the network half is created a moment after the settings are read.
            _timer = new Timer(_ => _ = TickAsync(), null, TimeSpan.FromSeconds(3), TimeSpan.FromSeconds(20));
        }

        private static async Task TickAsync()
        {
            if (!Relay.On) return;
            var svc = AirBridge.App.Peers;
            if (svc == null) return;
            if (Interlocked.Exchange(ref _busy, 1) == 1) return;
            try
            {
                foreach (var p in svc.Store.All())
                {
                    if (p.PausedBy != null) continue;                    // the user disconnected it: wait for Connect
                    if (svc.HasReadySession(p.Id)) continue;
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
