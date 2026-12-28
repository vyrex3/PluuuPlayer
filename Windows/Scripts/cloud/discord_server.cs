// Spielt das Discord-Programm auf der Leitung discord-ipc-0 und schreibt mit, was die App dorthin meldet.
// Start: dotnet run discord_server.cs -- mitschrift.log
using System.Buffers.Binary;
using System.IO.Pipes;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;

var readable = new JsonSerializerOptions { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };
void Note(string text) => File.AppendAllText(args[0], $"{DateTime.Now:HH:mm:ss.f} {text}\n");

Note("bereit");
while (true)
{
    await using var pipe = new NamedPipeServerStream("discord-ipc-0", PipeDirection.InOut, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous);
    await pipe.WaitForConnectionAsync();
    try
    {
        while (true)
        {
            var header = new byte[8];
            await pipe.ReadExactlyAsync(header);
            var text = new byte[BinaryPrimitives.ReadInt32LittleEndian(header.AsSpan(4))];
            await pipe.ReadExactlyAsync(text);
            var message = JsonNode.Parse(text)!;
            if (BinaryPrimitives.ReadInt32LittleEndian(header) == 0)
            {
                Note("verbunden");
                await Answer(pipe, """{"cmd":"DISPATCH","evt":"READY","data":{"v":1}}""");
            }
            else
            {
                Note(message["args"]?["activity"] is { } activity ? "zeigt " + activity.ToJsonString(readable) : "zeigt nichts");
                await Answer(pipe, """{"cmd":"SET_ACTIVITY","data":{},"evt":null}""");
            }
        }
    }
    catch (IOException) { Note("getrennt"); }
}

static async Task Answer(Stream pipe, string json)
{
    var text = Encoding.UTF8.GetBytes(json);
    var frame = new byte[8 + text.Length];
    BinaryPrimitives.WriteInt32LittleEndian(frame, 1);
    BinaryPrimitives.WriteInt32LittleEndian(frame.AsSpan(4), text.Length);
    text.CopyTo(frame, 8);
    await pipe.WriteAsync(frame);
}
