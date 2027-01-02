// Test-only Shell extension. Its different file types deliberately make QueryContextMenu
// take 450 ms on the first call or 2.2 s on every call. It never runs a command.
#include <windows.h>
#include <shlobj.h>
#include <atomic>
#include <new>
#include <strsafe.h>

static const CLSID ready_clsid = {0x23951756,0x4f5b,0x4dae,{0x9d,0xe6,0xb8,0xe5,0xc0,0xf0,0xc5,0x70}};
static const CLSID slow_clsid = {0xc92b7f13,0x36af,0x4ef1,{0xb5,0x04,0x5c,0xff,0x73,0x23,0x0a,0x21}};
static std::atomic<unsigned> ready_calls{0}, slow_calls{0};

static void record(bool slow, unsigned call, const char* phase, DWORD wait) {
    wchar_t path[32768];
    DWORD n = GetEnvironmentVariableW(L"BD_QA_MENU_LOG", path, ARRAYSIZE(path));
    if (!n || n >= ARRAYSIZE(path)) return;
    HANDLE f = CreateFileW(path, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (f == INVALID_HANDLE_VALUE) return;
    char line[128];
    StringCchPrintfA(line, ARRAYSIZE(line), "%s,%u,%s,%lu,%llu\r\n", slow ? "slow" : "ready", call, phase, wait, static_cast<unsigned long long>(GetTickCount64()));
    DWORD written;
    WriteFile(f, line, lstrlenA(line), &written, nullptr);
    CloseHandle(f);
}

class Handler final : public IShellExtInit, public IContextMenu {
    std::atomic<ULONG> refs{1};
    const bool slow;
public:
    explicit Handler(bool value) : slow(value) {}
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** out) override {
        if (!out) return E_POINTER;
        *out = nullptr;
        if (IsEqualIID(iid, IID_IUnknown) || IsEqualIID(iid, IID_IContextMenu)) *out = static_cast<IContextMenu*>(this);
        else if (IsEqualIID(iid, IID_IShellExtInit)) *out = static_cast<IShellExtInit*>(this);
        else return E_NOINTERFACE;
        AddRef(); return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() override { auto n = --refs; if (!n) delete this; return n; }
    HRESULT STDMETHODCALLTYPE Initialize(PCIDLIST_ABSOLUTE, IDataObject*, HKEY) override { return S_OK; }
    HRESULT STDMETHODCALLTYPE QueryContextMenu(HMENU menu, UINT at, UINT first, UINT last, UINT flags) override {
        if ((flags & CMF_DEFAULTONLY) || last <= first + 2) return MAKE_HRESULT(SEVERITY_SUCCESS, FACILITY_NULL, 0);
        const unsigned call = slow ? ++slow_calls : ++ready_calls;
        DWORD wait = slow ? 2200 : (call == 1 ? 450 : 20);
        record(slow, call, "begin", wait);
        Sleep(wait);
        record(slow, call, "end", wait);
        const wchar_t* labels[] = {slow ? L"BD QA slow A" : L"BD QA ready A", slow ? L"BD QA slow B" : L"BD QA ready B", slow ? L"BD QA slow C" : L"BD QA ready C"};
        for (UINT i=0;i<ARRAYSIZE(labels);++i)
            if (!InsertMenuW(menu, at+i, MF_BYPOSITION | MF_STRING, first+i, labels[i])) return E_FAIL;
        return MAKE_HRESULT(SEVERITY_SUCCESS, FACILITY_NULL, ARRAYSIZE(labels));
    }
    HRESULT STDMETHODCALLTYPE InvokeCommand(LPCMINVOKECOMMANDINFO) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE GetCommandString(UINT_PTR id, UINT kind, UINT*, LPSTR name, UINT cap) override {
        if (id >= 3) return E_INVALIDARG;
        if (kind == GCS_VALIDATEA || kind == GCS_VALIDATEW) return S_OK;
        if (!name || !cap) return E_POINTER;
        if (kind == GCS_VERBW) return StringCchPrintfW(reinterpret_cast<LPWSTR>(name), cap, L"bdqa%d%u", slow, static_cast<unsigned>(id));
        if (kind == GCS_VERBA) return StringCchPrintfA(name, cap, "bdqa%d%u", slow, static_cast<unsigned>(id));
        return E_NOTIMPL;
    }
};

class Factory final : public IClassFactory {
    std::atomic<ULONG> refs{1};
    const bool slow;
public:
    explicit Factory(bool value) : slow(value) {}
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** out) override {
        if (!out) return E_POINTER;
        *out = nullptr;
        if (!IsEqualIID(iid, IID_IUnknown) && !IsEqualIID(iid, IID_IClassFactory)) return E_NOINTERFACE;
        *out = static_cast<IClassFactory*>(this); AddRef(); return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() override { auto n = --refs; if (!n) delete this; return n; }
    HRESULT STDMETHODCALLTYPE CreateInstance(IUnknown* outer, REFIID iid, void** out) override {
        if (outer) return CLASS_E_NOAGGREGATION;
        Handler* h = new(std::nothrow) Handler(slow);
        if (!h) return E_OUTOFMEMORY;
        HRESULT hr = h->QueryInterface(iid, out);
        h->Release();
        return hr;
    }
    HRESULT STDMETHODCALLTYPE LockServer(BOOL) override { return S_OK; }
};
// The Windows SDK already declares these COM entry points. Export through the linker.
#pragma comment(linker, "/EXPORT:DllGetClassObject")
#pragma comment(linker, "/EXPORT:DllCanUnloadNow")
STDAPI DllGetClassObject(REFCLSID clsid, REFIID iid, void** out) {
    if (!IsEqualCLSID(clsid, ready_clsid) && !IsEqualCLSID(clsid, slow_clsid)) return CLASS_E_CLASSNOTAVAILABLE;
    Factory* f = new(std::nothrow) Factory(IsEqualCLSID(clsid, slow_clsid));
    if (!f) return E_OUTOFMEMORY;
    HRESULT hr = f->QueryInterface(iid, out);
    f->Release();
    return hr;
}
STDAPI DllCanUnloadNow() { return S_FALSE; }
