/*
 * aos-lobby.exe — lance un jeu DirectPlay directement dans une partie
 * multijoueur, comme le faisaient la MSN Gaming Zone ou GameRanger : on
 * enregistre le jeu auprès du lobby DirectPlay, puis RunApplication lui passe
 * la partie à créer (hôte) ou à rejoindre (adresse de l'hôte).
 *
 *   aos-lobby.exe host <exe Windows> <guid du jeu> <guid de la partie> <pseudo>
 *   aos-lobby.exe join <exe Windows> <guid du jeu> <guid de la partie> <pseudo> <ip de l'hôte>
 *
 * Avec AOS_LOBBY_SP={GUID} dans l'environnement, la partie passe par ce
 * fournisseur DirectPlay au lieu de TCP/IP (aosrelay.dll : le relais soloQ) ;
 * l'adresse de l'hôte ne sert alors pas.
 *
 * Revient quand le jeu se ferme. Programme Windows 32 bits (Wine), compilé par
 * engine/make-kit.sh avec i686-w64-mingw32-gcc. Il faut le DirectPlay de
 * Microsoft dans le préfixe (setup-prefix.sh directplay) : celui de Wine ne
 * sait pas créer de partie TCP/IP.
 */
#define INITGUID
#include <windows.h>
#include <objbase.h>
#include <stdio.h>
#include <string.h>
#include <dplay.h>
#include <dplobby.h>

static int fail(const char *what, HRESULT hr)
{
    printf("ERROR: %s (0x%08lx)\n", what, (unsigned long)hr);
    fflush(stdout);
    return 1;
}

static int parse_guid(const char *s, GUID *g)
{
    WCHAR w[64];
    if (!MultiByteToWideChar(CP_ACP, 0, s, -1, w, 64)) return 0;
    return SUCCEEDED(CLSIDFromString(w, g));
}

int main(int argc, char **argv)
{
    IDirectPlayLobbyA *lobby1 = NULL;
    IDirectPlayLobby3A *lobby = NULL;
    DPAPPLICATIONDESC app;
    DPSESSIONDESC2 session;
    DPNAME player;
    DPLCONNECTION conn;
    GUID appGuid, sessionGuid, spGuid = DPSPGUID_TCPIP;
    char spEnv[64];
    char path[MAX_PATH], file[MAX_PATH], *slash;
    char address[256];
    DWORD addressSize = sizeof(address), appID = 0;
    const char *ip;
    BOOL host;
    HRESULT hr;
    HANDLE proc;

    if (argc < 6 || (strcmp(argv[1], "host") && strcmp(argv[1], "join"))) {
        printf("ERROR: usage : aos-lobby.exe host|join <exe> <guid jeu> <guid partie> <pseudo> [ip]\n");
        return 2;
    }
    host = !strcmp(argv[1], "host");
    if (GetEnvironmentVariableA("AOS_LOBBY_SP", spEnv, sizeof(spEnv)) && !parse_guid(spEnv, &spGuid)) {
        printf("ERROR: AOS_LOBBY_SP invalide\n");
        return 2;
    }
    ip = host || argc < 7 ? "" : argv[6];
    if (!parse_guid(argv[3], &appGuid) || !parse_guid(argv[4], &sessionGuid)) {
        printf("ERROR: GUID invalide\n");
        return 2;
    }
    lstrcpynA(path, argv[2], MAX_PATH);
    slash = strrchr(path, '\\');
    if (!slash) { printf("ERROR: chemin Windows attendu : %s\n", argv[2]); return 2; }
    lstrcpynA(file, slash + 1, MAX_PATH);
    *slash = 0;

    CoInitialize(NULL);
    hr = DirectPlayLobbyCreateA(NULL, &lobby1, NULL, NULL, 0);
    if (FAILED(hr)) return fail("DirectPlay lobby indisponible", hr);
    hr = IDirectPlayLobby_QueryInterface(lobby1, &IID_IDirectPlayLobby3A, (void **)&lobby);
    if (FAILED(hr)) return fail("DirectPlay lobby 3 indisponible", hr);

    /* enregistre le jeu (clé HKLM\Software\Microsoft\DirectPlay\Applications) */
    ZeroMemory(&app, sizeof(app));
    app.dwSize = sizeof(app);
    app.lpszApplicationNameA = (LPSTR)"Age of Silicon";
    app.guidApplication = appGuid;
    app.lpszFilenameA = file;
    app.lpszCommandLineA = (LPSTR)"";
    app.lpszPathA = path;
    app.lpszCurrentDirectoryA = path;
    hr = IDirectPlayLobby_RegisterApplication(lobby, 0, &app);
    if (FAILED(hr)) return fail("enregistrement du jeu auprès de DirectPlay", hr);

    /* adresse TCP/IP : vide pour l'hôte, IP de l'hôte pour celui qui rejoint */
    hr = IDirectPlayLobby_CreateAddress(lobby, &spGuid, &DPAID_INet,
                                        (LPVOID)ip, (DWORD)strlen(ip) + 1, address, &addressSize);
    if (FAILED(hr)) return fail("adresse TCP/IP", hr);

    ZeroMemory(&session, sizeof(session));
    session.dwSize = sizeof(session);
    session.dwFlags = DPSESSION_KEEPALIVE;
    session.guidInstance = sessionGuid;
    session.guidApplication = appGuid;
    session.dwMaxPlayers = 8;
    session.lpszSessionNameA = (LPSTR)"Age of Silicon SoloQ";

    ZeroMemory(&player, sizeof(player));
    player.dwSize = sizeof(player);
    player.lpszShortNameA = argv[5];
    player.lpszLongNameA = argv[5];

    ZeroMemory(&conn, sizeof(conn));
    conn.dwSize = sizeof(conn);
    conn.dwFlags = host ? DPLCONNECTION_CREATESESSION : DPLCONNECTION_JOINSESSION;
    conn.lpSessionDesc = &session;
    conn.lpPlayerName = &player;
    conn.guidSP = spGuid;
    conn.lpAddress = address;
    conn.dwAddressSize = addressSize;

    printf("==> %s\n", host ? "Création de la partie" : "Connexion à la partie de l'hôte");
    fflush(stdout);
    hr = IDirectPlayLobby_RunApplication(lobby, 0, &appID, &conn, NULL);
    if (FAILED(hr)) return fail("lancement du jeu par le lobby DirectPlay", hr);

    /* attend la fin du jeu (appID = identifiant du processus) */
    proc = OpenProcess(SYNCHRONIZE, FALSE, appID);
    if (proc) {
        WaitForSingleObject(proc, INFINITE);
        CloseHandle(proc);
    } else {
        Sleep(5000);
    }
    IDirectPlayLobby_Release(lobby);
    IDirectPlayLobby_Release(lobby1);
    CoUninitialize();
    return 0;
}
