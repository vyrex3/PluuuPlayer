using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using PluuuPlayer.Core;
using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Views;

/// <summary>Anmeldung am Server: erst die Adresse, dann Quick Connect oder Passwort.</summary>
public sealed class LoginView : View
{
    private sealed record Server(JellyfinClient Client, string Name, bool OffersQuickConnect);

    private Server? _server;
    private string _address = "";
    private string _userName = "";
    private string? _code;
    private string? _failure;
    private bool _isWorking;
    private CancellationTokenSource? _quickConnect;
    private TextBlock? _codeText;
    /// <summary>Warum es gerade keinen Code gibt. Die App versucht es trotzdem weiter.</summary>
    private string? _codeFailure;

    public LoginView() => _failure = AppModel.Shared.TakeLoginNotice();

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        _quickConnect?.Cancel();
    }

    protected override Control Build()
    {
        var logo = Ui.Column(8,
            new Mascot().Sized(height: 170), new Lettering(() => Ui.Text("Pluuu Player", 38, FontWeight.Black)).Align(HorizontalAlignment.Center));
        List<Control?> sections = [logo];
        if (_server is null)
        {
            var accounts = AppModel.Accounts;
            if (accounts.Count > 0) sections.Add(Form.Section("Gemerkte Konten", "Ein Klick genügt.", accounts.Select(account => (Control?)Ui.Columns("*,Auto", 8,
                Form.Link(Symbols.Person, account.Name, account.Use, note: account.Server),
                new SquishButton(Ui.Icon(Symbols.Close, 18).Margin(8, 8, 8, 8), () =>
                {
                    account.Forget();
                    Refresh();
                }).Named($"{account.Name} vergessen")))));
            sections.Add(ServerSection());
        }
        else sections.AddRange(SignInSections(_server));
        if (_failure is not null) sections.Add(Form.Section(null, null, Form.Message(Symbols.Warning, _failure)));
        var page = Ui.Column(26, sections);
        page.MaxWidth = 480;
        page.VerticalAlignment = VerticalAlignment.Center;
        page.IsEnabled = !_isWorking;
        page.Margin(28, MainWindow.TitleBar + 10, 28, 40);
        return Ui.Layers(Ui.Scroll(page), _isWorking ? new BusyRing(52) : null);
    }

    private static TextBox Field(string placeholder, string text, Action<string> changed, Action submit, bool isPassword = false)
    {
        var box = new TextBox { PlaceholderText = placeholder, Text = text, FontSize = 16, MinHeight = 42, VerticalContentAlignment = VerticalAlignment.Center, PasswordChar = isPassword ? '●' : '\0' }
            .Named(placeholder, showsTip: false);
        if (isPassword) box.RevealPassword = false;
        box.TextChanged += (_, _) => changed(box.Text ?? "");
        box.KeyDown += (_, e) =>
        {
            if (e.Key != Key.Enter) return;
            e.Handled = true;
            submit();
        };
        return box;
    }

    private Control ServerSection()
    {
        var connect = new ThemedButton("Verbinden", true, Connect) { IsEnabled = _address.Length > 0, HorizontalAlignment = HorizontalAlignment.Center };
        var field = Field("Adresse, z. B. 192.168.1.5:8096", _address, text =>
        {
            _address = text;
            connect.IsEnabled = text.Trim().Length > 0;
        }, Connect).FocusWhenShown();
        return Form.Section("Jellyfin-Server", null, field.Margin(0, 6, 0, 6), connect.Margin(0, 8, 0, 10));
    }

    private IEnumerable<Control?> SignInSections(Server server)
    {
        yield return Form.Section(null,
            server.Client.BaseUrl.Scheme == "http"
                ? "Die Verbindung ist unverschlüsselt. Im eigenen Heimnetz ist das üblich, unterwegs solltest du HTTPS verwenden." : null,
            Form.Value("Server", server.Name), Form.Value("Adresse", server.Client.BaseUrl.AbsoluteUri.TrimEnd('/')),
            Form.Link(Symbols.Server, "Anderer Server", () =>
            {
                _quickConnect?.Cancel();
                (_server, _code, _codeFailure, _failure) = (null, null, null, null);
                Refresh();
            }));
        if (server.OffersQuickConnect)
        {
            _codeText = new TextBlock { Text = _code ?? "· · ·", FontFamily = new FontFamily("Cascadia Mono, Consolas"), FontSize = 36, FontWeight = FontWeight.Bold, LetterSpacing = 4 }
                .Align(HorizontalAlignment.Center).Margin(0, 6, 0, 6);
            yield return Form.Section("Quick Connect", "Gib den Code in Jellyfin auf einem angemeldeten Gerät unter Quick Connect ein.", _codeText,
                _codeFailure is null ? null : Form.Message(Symbols.Warning, _codeFailure));
        }
        var password = "";
        void Submit() => SignIn(server, password);
        var signIn = new ThemedButton("Anmelden", true, Submit) { IsEnabled = _userName.Length > 0, HorizontalAlignment = HorizontalAlignment.Center };
        yield return Form.Section("Mit Passwort", null,
            Field("Benutzername", _userName, text =>
            {
                _userName = text;
                signIn.IsEnabled = text.Length > 0;
            }, Submit).Margin(0, 6, 0, 6),
            Field("Passwort", "", text => password = text, Submit, isPassword: true).Margin(0, 6, 0, 6), signIn.Margin(0, 8, 0, 10));
    }

    private void Connect() => Run(async () =>
    {
        var (client, server) = await JellyfinClient.Discover(_address, AppModel.Shared.Info);
        _server = new Server(client, server.ServerName ?? "Jellyfin", await client.IsQuickConnectEnabled());
        if (_server.OffersQuickConnect) RunQuickConnect(_server);
    });

    private void SignIn(Server server, string password) => Run(async () =>
        AppModel.Shared.SignedIn(await server.Client.SignIn(_userName, password), server.Name));

    private async void Run(Func<Task> work)
    {
        if (_isWorking) return;
        (_failure, _isWorking) = (null, true);
        Refresh();
        try { await work(); }
        catch (Exception error) { _failure = Formats.ErrorText(error); }
        _isWorking = false;
        Refresh();
    }

    /// <summary>Fragt alle paar Sekunden, ob der Code bestätigt wurde. Läuft ein Code ab, holt es einen neuen.</summary>
    private async void RunQuickConnect(Server server)
    {
        _quickConnect?.Cancel();
        var cancel = (_quickConnect = new CancellationTokenSource()).Token;
        while (!cancel.IsCancellationRequested)
        {
            try
            {
                QuickConnectState request;
                try { request = await server.Client.StartQuickConnect(cancel); }
                catch (Exception error) when (error is not OperationCanceledException)
                {
                    ShowCodeFailure($"Der Server gibt gerade keinen Code heraus. {Formats.ErrorText(error)}");
                    throw;
                }
                ShowCodeFailure(null);
                ShowCode(request.Code);
                while (true)
                {
                    await Task.Delay(TimeSpan.FromSeconds(3), cancel);
                    if (!(await server.Client.QuickConnectState(request.Secret, cancel)).Authenticated) continue;
                    var client = await server.Client.SignIn(request.Secret, cancel);
                    AppModel.Shared.SignedIn(client, server.Name);
                    return;
                }
            }
            catch (OperationCanceledException) { return; }
            catch (Exception)
            {
                ShowCode(null);
                try { await Task.Delay(TimeSpan.FromSeconds(5), cancel); }
                catch (OperationCanceledException) { return; }
            }
        }
    }

    private void ShowCodeFailure(string? text)
    {
        if (_codeFailure == text) return;
        _codeFailure = text;
        Refresh();
    }

    private void ShowCode(string? code)
    {
        _code = code;
        if (_codeText is not null) _codeText.Text = code ?? "· · ·";
    }
}
