# Signal Forge 폴더에서 실행: docker build -t signal-forge:ddsclient .
# 먼저 eng/prepare-ddsclient.ps1 또는 .sh로 고정 커밋의 메시지 코드를 생성한다.
FROM mcr.microsoft.com/dotnet/sdk:9.0 AS sources
WORKDIR /src/Signal-Forge
COPY . /src/Signal-Forge/
ARG DDS_MODULE_SELECTION=

FROM sources AS build
RUN dotnet publish ASAP.csproj -c Release -o /app/publish --configfile /src/Signal-Forge/nuget.config \
    -p:DirectoryBuildPropsPath=/src/Signal-Forge/eng/Integration.Build.props -p:DdsModuleSelectionFile="$DDS_MODULE_SELECTION" /p:UseAppHost=false

FROM sources AS test-build
RUN dotnet publish tests/SignalForge.DdsIntegrationTests/SignalForge.DdsIntegrationTests.csproj -c Release -o /app/tests \
    --configfile /src/Signal-Forge/nuget.config -p:DirectoryBuildPropsPath=/src/Signal-Forge/eng/Integration.Build.props -p:DdsModuleSelectionFile="$DDS_MODULE_SELECTION" /p:UseAppHost=false

# Dedicated short-lived test image: no web service, published ports, or persistent app volume.
FROM mcr.microsoft.com/dotnet/aspnet:9.0 AS integration-tests
WORKDIR /app
COPY --from=test-build /app/tests/ ./
ENTRYPOINT ["dotnet", "SignalForge.DdsIntegrationTests.dll"]

FROM mcr.microsoft.com/dotnet/aspnet:9.0 AS final
WORKDIR /app

COPY --from=build /app/publish ./

ENV ASPNETCORE_URLS=http://+:5226
EXPOSE 5226
VOLUME ["/app/data"]

ENTRYPOINT ["dotnet", "ASAP.dll"]
