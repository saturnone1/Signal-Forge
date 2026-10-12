using ASAP.Dds;
using ASAP.Models.Dds;
using ASAP.Components.Shared;
using Microsoft.AspNetCore.Components;
using Microsoft.AspNetCore.Components.Web;
using Microsoft.AspNetCore.Components.Rendering;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.JSInterop;
using MudBlazor.Services;
using MudBlazor;

internal static class MessageSelectionProbe
{
    public static async Task RunRti()
    {
        // 프로덕션 망에는 접근하지 않는다. 별도 Domain의 루프백 UDP로 XML 구분 두 개를 검증한다.
        const string qos = """
        <dds><qos_library name="GroupTest"><qos_profile name="P">
        <participant_qos><transport_builtin><mask>UDPv4</mask></transport_builtin>
        <discovery><initial_peers><element>udpv4://127.0.0.1</element></initial_peers><multicast_receive_addresses/></discovery>
        <property><value><element><name>dds.transport.UDPv4.builtin.parent.allow_interfaces</name><value>127.0.0.1</value></element></value></property>
        </participant_qos>
        <datawriter_qos><reliability><kind>RELIABLE_RELIABILITY_QOS</kind></reliability><history><kind>KEEP_ALL_HISTORY_QOS</kind></history></datawriter_qos>
        <datareader_qos><reliability><kind>RELIABLE_RELIABILITY_QOS</kind></reliability><history><kind>KEEP_ALL_HISTORY_QOS</kind></history></datareader_qos>
        </qos_profile></qos_library></dds>
        """;
        var module = BuiltMessageRegistry.Get("ModuleGroups");
        var topics = module.Types.Keys.Select(name => new DdsTopicConfig
            { TopicName = "Alias_" + DdsMessageSelection.ShortName(name), TypeName = name, Direction = DdsTopicDirection.Both, QosProfileName = "P" }).ToArray();
        var json = DdsTopicSettings.Write(topics);
        var factory = new DdsParticipantHostFactory(Microsoft.Extensions.Logging.Abstractions.NullLoggerFactory.Instance);
        await using var receiver = factory.Create(new DdsTransportSettings { DomainId = 197 }, module.ContractXml, json, qos, "ModuleGroups", "GroupTest");
        await using var sender = factory.Create(new DdsTransportSettings { DomainId = 197 }, module.ContractXml, json, qos, "ModuleGroups", "GroupTest");
        var seen = new System.Collections.Concurrent.ConcurrentDictionary<(string, ulong), bool>();
        var arrived = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var duplicates = 0;
        var subscriptions = new List<IDisposable>();
        try
        {
            foreach (var topic in topics)
            {
                subscriptions.Add(receiver.Subscribe(topic.TopicName, topic.TypeName, "GroupTest::P", sample =>
                {
                    using var document = System.Text.Json.JsonDocument.Parse(sample.Json);
                    if (!seen.TryAdd((topic.TypeName, document.RootElement.GetProperty("Counter").GetUInt64()), true)) Interlocked.Increment(ref duplicates);
                    if (seen.Count == topics.Length * 100) arrived.TrySetResult();
                }));
                sender.PreparePublisher(topic.TopicName, topic.TypeName, "GroupTest::P");
                sender.WaitForSubscribers(topic.TopicName, topic.TypeName, "GroupTest::P", 1, TimeSpan.FromSeconds(10));
            }
            foreach (var topic in topics)
            {
                using var sample = sender.CreateSample(topic.TypeName);
                for (var counter = 0; counter < 100; counter++)
                {
                    DdsJsonConverter.ApplyJson(sample, $"{{\"Counter\":{counter}}}");
                    sender.Publish(topic.TopicName, topic.TypeName, "GroupTest::P", sample);
                }
            }
            await arrived.Task.WaitAsync(TimeSpan.FromSeconds(10));
            if (duplicates != 0) throw new InvalidOperationException("중복 수신");
            Console.WriteLine($"STRUCT·MSG 모듈별 별칭 토픽의 실제 DDS 송수신 통과: {seen.Count}건, 중복 {duplicates}건");
        }
        finally { foreach (var subscription in subscriptions) subscription.Dispose(); }
    }

    public static async Task Run()
    {
        var checks = 0;
        void Check(bool success, string description)
        {
            if (!success) throw new InvalidOperationException(description);
            checks++;
            Console.WriteLine("통과: " + description);
        }

        var choices = DdsMessageSelection.Types(["MSG::Same", "STRUCT::Same", "Outer::STRUCT::Nested", "MSG::Same"]);
        Check(choices.Count == 3, "같은 타입 중복 제거, 다른 XML 모듈의 같은 이름 보존");
        Check(choices.Single(item => item.Value == "Outer::STRUCT::Nested").XmlModule == "Outer::STRUCT", "중첩 모듈 전체 경로 유지");
        Check(DdsMessageSelection.ShortName("Outer::STRUCT::Nested") == "Nested", "표시 이름만 단축");
        Check(DdsMessageSelection.ModulePath("Plain") == "(전역)", "모듈 없는 계약도 표시 가능");
        Check(choices.Single(item => item.XmlModule == "STRUCT").Value == "STRUCT::Same", "선택값은 완전한 DDS 타입명 유지");
        DdsTopicConfig Topic(string name, string type, DdsTopicDirection direction) => new()
            { TopicName = name, TypeName = type, Direction = direction, QosProfileName = "P" };
        var topics = new[] { Topic("alias-tx", "STRUCT::Same", DdsTopicDirection.Publish),
            Topic("alias-rx", "MSG::Same", DdsTopicDirection.Subscribe), Topic("shared", "Outer::MSG::Same", DdsTopicDirection.Both) };
        var send = DdsMessageSelection.Topics(topics, DdsTopicDirection.Publish);
        var receive = DdsMessageSelection.Topics(topics, DdsTopicDirection.Subscribe);
        Check(send.Count == 2 && send.All(item => item.Value != "alias-rx"), "송신 선택에서 수신 전용 제외");
        Check(receive.Count == 2 && receive.All(item => item.Value != "alias-tx"), "수신 선택에서 송신 전용 제외");
        Check(send.Single(item => item.XmlModule == "STRUCT").Value == "alias-tx", "토픽 별칭은 타입명과 독립적으로 유지");
        var ddssim = BuiltMessageRegistry.Get("DDSSim");
        Check(!DdsMessageSelection.Types(ddssim.Types.Keys).Any(item => item.XmlModule == "STRUCT"), "topLevel=false 보조 STRUCT를 송수신 타입으로 노출하지 않음");
        Check(DdsMessageSelection.Types(BuiltMessageRegistry.Get("NetworkA").Types.Keys).Single().XmlModule == "Common", "다른 라이브러리의 XML 모듈 경로 사용");
        using (var source = typeof(MessageSelectionProbe).Assembly.GetManifestResourceStream("Tests.ProfileForm.razor")!)
        using (var reader = new StreamReader(source))
        {
            var markup = await reader.ReadToEndAsync();
            Check(!System.Text.RegularExpressions.Regex.IsMatch(markup,
                "<(?:MudSelect|MudTextField)\\b(?=[^>]*\\bT=\"string\")(?=[^>]*\\bValue=\"(?:_|topic\\.|qos\\.))[^>]*>"),
                "프로필·토픽·QoS 문자열 입력의 동적 값은 명시적 Razor 바인딩 사용");
        }
        var services = new ServiceCollection();
        services.AddLogging();
        services.AddMudServices();
        services.AddSingleton<IJSRuntime, NoBrowserJavascript>();
        services.AddSingleton<NavigationManager, TestNavigation>();
        await using var provider = services.BuildServiceProvider();
        await using var renderer = new HtmlRenderer(provider, provider.GetRequiredService<ILoggerFactory>());
        var html = await renderer.Dispatcher.InvokeAsync(async () =>
        {
            var root = await renderer.RenderComponentAsync<SelectionHarness>(ParameterView.FromDictionary(
                new Dictionary<string, object?> { ["Items"] = choices, ["Value"] = "STRUCT::Same", ["Label"] = "송신 토픽" }));
            return System.Net.WebUtility.HtmlDecode(root.ToHtmlString());
        });
        Check(html.Contains("XML 모듈") && html.Contains("STRUCT") && html.Contains("송신 토픽"), "실제 Razor 렌더링에서 XML 모듈과 송신 선택 표시");
        Check(html.Contains("value=\"STRUCT\""), "XML 모듈 선택값을 변수 이름 문자열이 아닌 실제 경로로 렌더링");
        Check(!html.Contains("Outer::STRUCT::Nested"), "선택하지 않은 모듈의 메시지는 하위 목록에서 제외");

        // UI 이벤트의 값 전달을 직접 검증한다. 브라우저 클릭 검사를 대체했다고 주장하지 않는다.
        var changed = new List<string>();
        var component = new DdsModuleMessageSelect();
        typeof(DdsModuleMessageSelect).GetProperty("Items")!.SetValue(component, choices);
        typeof(DdsModuleMessageSelect).GetProperty("Value")!.SetValue(component, "STRUCT::Same");
        typeof(DdsModuleMessageSelect).GetProperty("ValueChanged")!.SetValue(component,
            EventCallback.Factory.Create<string>(changed, (string value) => changed.Add(value)));
        var flags = System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance;
        typeof(DdsModuleMessageSelect).GetMethod("OnParametersSet", flags)!.Invoke(component, null);
        async Task Choose(string method, string value) => await (Task)typeof(DdsModuleMessageSelect).GetMethod(method, flags)!.Invoke(component, [value])!;
        await Choose("SelectModule", "STRUCT");
        Check(changed.Count == 0, "같은 XML 모듈 재선택은 메시지와 payload를 변경하지 않음");
        await Choose("SelectModule", "MSG");
        Check(changed.SequenceEqual(["MSG::Same"]), "다른 모듈 선택 시 해당 모듈의 정규 타입명 전달");
        await Choose("SelectMessage", "Outer::STRUCT::Nested");
        Check(changed.Count == 1, "현재 모듈 밖의 선택 이벤트 거부");
        Console.WriteLine($"XML 모듈 선택 검사 {checks}개 통과");
    }

    private sealed class NoBrowserJavascript : IJSRuntime
    {
        public ValueTask<TValue> InvokeAsync<TValue>(string identifier, object?[]? args) => ValueTask.FromResult(default(TValue)!);
        public ValueTask<TValue> InvokeAsync<TValue>(string identifier, CancellationToken cancellationToken, object?[]? args) => ValueTask.FromResult(default(TValue)!);
    }

    private sealed class TestNavigation : NavigationManager
    {
        public TestNavigation() => Initialize("http://localhost/", "http://localhost/");
        protected override void NavigateToCore(string uri, bool forceLoad) => throw new NotSupportedException("렌더링 검사에서는 탐색하지 않습니다.");
    }

    public sealed class SelectionHarness : ComponentBase
    {
        [Parameter] public IReadOnlyList<DdsMessageChoice> Items { get; set; } = [];
        [Parameter] public string? Value { get; set; }
        [Parameter] public string Label { get; set; } = "메시지";
        protected override void BuildRenderTree(RenderTreeBuilder builder)
        {
            builder.OpenComponent<MudPopoverProvider>(0);
            builder.CloseComponent();
            builder.OpenComponent<DdsModuleMessageSelect>(1);
            builder.AddAttribute(2, "Items", Items);
            builder.AddAttribute(3, "Value", Value);
            builder.AddAttribute(4, "Label", Label);
            builder.CloseComponent();
        }
    }
}
