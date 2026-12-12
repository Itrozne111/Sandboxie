// Unit tests for Sandboxie/core/svc/DiscPolicy.cpp (pure functions, no SbieSvc/driver).
// Built and run by build-policy-test.ps1; exit code 0 = all passed.

#include <windows.h>
#include <cstdio>
#include <string>
#include <vector>
#include "../../../Sandboxie/core/svc/DiscPolicy.h"

static int g_failed = 0, g_checks = 0;
#define CHECK(expr) do { ++g_checks; if (!(expr)) { ++g_failed; printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #expr); } } while (0)

static DWORD Mask(const wchar_t* letters) { DWORD m = 0; for (; *letters; ++letters) m |= 1u << (*letters - L'A'); return m; }

static void PathUnderRoot()
{
    const std::wstring root = L"X:\\Library\\Installations";
    CHECK(Disc_PathUnderRoot(L"X:\\Library\\Installations\\(1)Game\\_disc\\a.iso", root));
    CHECK(!Disc_PathUnderRoot(L"X:\\Library\\Installations2\\x.iso", root));
    CHECK(Disc_PathUnderRoot(L"\\\\?\\X:\\Library\\Installations\\(1)Game\\_disc\\a.iso", root));
    CHECK(Disc_PathUnderRoot(L"x:\\LIBRARY\\installations\\(1)Game\\a.iso", root));
    CHECK(!Disc_PathUnderRoot(L"X:\\Library\\Installations", root));
    CHECK(Disc_PathUnderRoot(L"X:\\Library\\Installations\\a.iso", root + L"\\"));
    // SbieApi_QueryConf returns roots in NT form; the image is compared by its NT path
    CHECK(Disc_PathUnderRoot(L"\\Device\\HarddiskVolume2\\Library\\Downloads\\_t\\Extract\\DISC1.iso",
                             L"\\Device\\HarddiskVolume2\\Library\\Downloads"));
    CHECK(!Disc_PathUnderRoot(L"\\Device\\HarddiskVolume22\\Library\\Downloads\\a.iso",
                              L"\\Device\\HarddiskVolume2\\Library\\Downloads"));
}

static void IsLocalDosPath()
{
    // SbieSvc opens the image as SYSTEM: only local drive paths, never UNC shares or pipes
    CHECK(Disc_IsLocalDosPath(L"X:\\Library\\Installations\\(1)Game\\_disc\\a.iso"));
    CHECK(Disc_IsLocalDosPath(L"\\\\?\\X:\\Library\\a.iso"));
    CHECK(!Disc_IsLocalDosPath(L"\\\\host\\share\\a.iso"));
    CHECK(!Disc_IsLocalDosPath(L"\\\\?\\UNC\\host\\share\\a.iso"));
    CHECK(!Disc_IsLocalDosPath(L"\\\\.\\pipe\\x"));
    CHECK(!Disc_IsLocalDosPath(L"\\Device\\HarddiskVolume2\\Library\\a.iso"));
    CHECK(!Disc_IsLocalDosPath(L"X:relative.iso"));
    CHECK(!Disc_IsLocalDosPath(L"1:\\a.iso"));
    CHECK(!Disc_IsLocalDosPath(L""));
}

static void DirsToCheck()
{
    // every folder between the image and the root's direct child (the game or title folder)
    const std::wstring root = L"\\Device\\HarddiskVolume2\\Library\\Downloads";
    auto a = Disc_DirsToCheck(root + L"\\T\\Extract\\1. Base Game\\Disc1.iso", root);
    CHECK(a.size() == 2 && a[0] == root + L"\\T\\Extract\\1. Base Game" && a[1] == root + L"\\T\\Extract");
    auto b = Disc_DirsToCheck(root + L"\\T\\Extract\\Disc1.iso", root + L"\\");
    CHECK(b.size() == 1 && b[0] == root + L"\\T\\Extract");
    CHECK(Disc_DirsToCheck(root + L"\\T\\Disc1.iso", root).empty());       // in the title folder itself
    CHECK(Disc_DirsToCheck(root + L"\\Disc1.iso", root).empty());          // in the root
    CHECK(Disc_DirsToCheck(L"\\Device\\HarddiskVolume2\\Other\\T\\Extract\\a.iso", root).empty());
    const std::wstring inst = L"\\Device\\HarddiskVolume2\\Library\\Installations";
    auto c = Disc_DirsToCheck(inst + L"\\(1)Game\\_disc\\Disc1.iso", inst);
    CHECK(c.size() == 1 && c[0] == inst + L"\\(1)Game\\_disc");
}

static std::vector<BYTE> Sectors(int n) { return std::vector<BYTE>(2048 * n, 0); }

static void IsIsoOrUdf()
{
    // the buffer starts at sector 16 of the image
    auto iso = Sectors(3);
    memcpy(&iso[0], "\x01" "CD001", 6);
    CHECK(Disc_IsIsoOrUdf(iso.data(), iso.size()));

    auto udf = Sectors(3);
    memcpy(&udf[1], "BEA01", 5);
    memcpy(&udf[2048 + 1], "NSR02", 5);
    CHECK(Disc_IsIsoOrUdf(udf.data(), udf.size()));

    auto udf3 = Sectors(3);
    memcpy(&udf3[1], "BEA01", 5);
    memcpy(&udf3[2048 + 1], "NSR03", 5);
    CHECK(Disc_IsIsoOrUdf(udf3.data(), udf3.size()));

    auto zeros = Sectors(3);
    CHECK(!Disc_IsIsoOrUdf(zeros.data(), zeros.size()));

    auto shortbuf = Sectors(2);
    memcpy(&shortbuf[0], "\x01" "CD001", 6);
    CHECK(!Disc_IsIsoOrUdf(shortbuf.data(), shortbuf.size()));
}

static void AssignLetters()
{
    const DWORD used = Mask(L"CDEFGUVWXZ");
    auto a = Disc_AssignLetters(used, L'Q', 2, {});
    CHECK(a.size() == 2 && a[0] == L'Q' && a[1] == L'R');

    auto b = Disc_AssignLetters(used | Mask(L"Q"), L'Q', 1, { L'Q' });
    CHECK(b.empty());

    auto c = Disc_AssignLetters(used, L'Q', 2, { L'S', 0 });
    CHECK(c.size() == 2 && c[0] == L'S' && c[1] == L'Q');

    // never A or B, and wraps past Z to the lowest free letter
    auto d = Disc_AssignLetters(Mask(L"CDEFGHIJKLMNOPQRSTUVWXYZ"), L'Q', 1, {});
    CHECK(d.empty());

    auto e = Disc_AssignLetters(Mask(L"CDEFGQRSTUVWXYZ"), L'Q', 1, {});
    CHECK(e.size() == 1 && e[0] == L'H');
}

static void FindGameDiscs()
{
    wchar_t tmp[MAX_PATH];
    GetTempPathW(MAX_PATH, tmp);
    std::wstring root = std::wstring(tmp) + L"disc-policy-test\\Installations";
    std::wstring game = root + L"\\(5)T";
    CreateDirectoryW((std::wstring(tmp) + L"disc-policy-test").c_str(), NULL);
    CreateDirectoryW(root.c_str(), NULL);
    CreateDirectoryW(game.c_str(), NULL);
    CreateDirectoryW((game + L"\\bin").c_str(), NULL);
    CreateDirectoryW((game + L"\\_disc").c_str(), NULL);
    for (const wchar_t* f : { L"Disc2.iso", L"disc1.ISO", L"readme.txt" }) {
        HANDLE h = CreateFileW((game + L"\\_disc\\" + f).c_str(), GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL);
        CloseHandle(h);
    }

    auto found = Disc_FindGameDiscs(game + L"\\bin\\game.exe", { root });
    CHECK(found.size() == 2);
    if (found.size() == 2) {
        CHECK(found[0] == game + L"\\_disc\\disc1.ISO");
        CHECK(found[1] == game + L"\\_disc\\Disc2.iso");
    }
    CHECK(Disc_FindGameDiscs(L"C:\\Windows\\notepad.exe", { root }).empty());
    // a file directly in the root is not inside a game folder
    CHECK(Disc_FindGameDiscs(root + L"\\loose.exe", { root }).empty());
}

int main()
{
    PathUnderRoot();
    IsLocalDosPath();
    DirsToCheck();
    IsIsoOrUdf();
    AssignLetters();
    FindGameDiscs();
    if (g_failed) { printf("%d of %d checks FAILED\n", g_failed, g_checks); return 1; }
    printf("ALL PASSED (%d checks)\n", g_checks);
    return 0;
}
