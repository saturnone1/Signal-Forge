using ASAP.Models.Dds;

namespace ASAP.Dds;

/// <summary>XML 내부 모듈 경로를 표시용으로 분리한다. DDS 타입명과 토픽 식별자는 변경하지 않는다.</summary>
public sealed record DdsMessageChoice(string Value, string TypeName, string Label)
{
    // 마지막 :: 앞의 전체 경로를 유지한다. 서로 다른 중첩 모듈의 같은 이름이 합쳐지면 안 된다.
    public string XmlModule => DdsMessageSelection.ModulePath(TypeName);
}

public static class DdsMessageSelection
{
    public static string ModulePath(string typeName)
    {
        var separator = typeName.LastIndexOf("::", StringComparison.Ordinal);
        return separator < 0 ? "(전역)" : typeName[..separator];
    }

    public static string ShortName(string typeName)
    {
        var separator = typeName.LastIndexOf("::", StringComparison.Ordinal);
        return separator < 0 ? typeName : typeName[(separator + 2)..];
    }

    public static IReadOnlyList<DdsMessageChoice> Types(IEnumerable<string> types) => types
        .Distinct(StringComparer.Ordinal).OrderBy(name => name, StringComparer.Ordinal)
        .Select(name => new DdsMessageChoice(name, name, ShortName(name))).ToArray();

    public static IReadOnlyList<DdsMessageChoice> Topics(IEnumerable<DdsTopicConfig> topics, DdsTopicDirection direction) => topics
        .Where(topic => topic.Direction == DdsTopicDirection.Both || topic.Direction == direction)
        .OrderBy(topic => topic.TypeName, StringComparer.Ordinal).ThenBy(topic => topic.TopicName, StringComparer.Ordinal)
        .Select(topic => new DdsMessageChoice(topic.TopicName, topic.TypeName,
            $"{topic.TopicName} · {ShortName(topic.TypeName)}")).ToArray();
}
