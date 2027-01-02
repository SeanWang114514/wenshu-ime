#include "../WeaselTSF/stdafx.h"
#include <WeaselIPC.h>
#include <WeaselIPCData.h>
#include <iostream>
#include <stdexcept>
#include <string>
#define private public
#include "../WeaselTSF/WeaselTSF.h"
#undef private

static void Require(HRESULT result, const char* operation) {
  if (FAILED(result)) {
    std::cerr << operation << ": 0x" << std::hex << result << '\n';
    throw std::runtime_error(operation);
  }
}

class RejectedEditContext : public ITfContext {
 public:
  STDMETHODIMP QueryInterface(REFIID interface_id, void** object) override {
    if (!object)
      return E_POINTER;
    *object = nullptr;
    if (interface_id != IID_IUnknown && interface_id != IID_ITfContext)
      return E_NOINTERFACE;
    *object = static_cast<ITfContext*>(this);
    AddRef();
    return S_OK;
  }
  STDMETHODIMP_(ULONG) AddRef() override { return 2; }
  STDMETHODIMP_(ULONG) Release() override { return 1; }
  STDMETHODIMP RequestEditSession(TfClientId, ITfEditSession*, DWORD, HRESULT* result) override {
    ++requests;
    *result = TF_E_NOLOCK;
    return TF_E_NOLOCK;
  }
  STDMETHODIMP InWriteSession(TfClientId, BOOL*) override { return E_NOTIMPL; }
  STDMETHODIMP GetSelection(TfEditCookie, ULONG, ULONG, TF_SELECTION*, ULONG*) override { return E_NOTIMPL; }
  STDMETHODIMP SetSelection(TfEditCookie, ULONG, const TF_SELECTION*) override { return E_NOTIMPL; }
  STDMETHODIMP GetStart(TfEditCookie, ITfRange**) override { return E_NOTIMPL; }
  STDMETHODIMP GetEnd(TfEditCookie, ITfRange**) override { return E_NOTIMPL; }
  STDMETHODIMP GetActiveView(ITfContextView**) override { return E_NOTIMPL; }
  STDMETHODIMP EnumViews(IEnumTfContextViews**) override { return E_NOTIMPL; }
  STDMETHODIMP GetStatus(TF_STATUS*) override { return E_NOTIMPL; }
  STDMETHODIMP GetProperty(REFGUID, ITfProperty**) override { return E_NOTIMPL; }
  STDMETHODIMP GetAppProperty(REFGUID, ITfReadOnlyProperty**) override { return E_NOTIMPL; }
  STDMETHODIMP TrackProperties(const GUID**, ULONG, const GUID**, ULONG, ITfReadOnlyProperty**) override { return E_NOTIMPL; }
  STDMETHODIMP EnumProperties(IEnumTfProperties**) override { return E_NOTIMPL; }
  STDMETHODIMP GetDocumentMgr(ITfDocumentMgr**) override { return E_NOTIMPL; }
  STDMETHODIMP CreateRangeBackup(TfEditCookie, ITfRange*, ITfRangeBackup**) override { return E_NOTIMPL; }
  int requests = 0;
};

class CancellationSession : public ITfEditSession {
 public:
  CancellationSession(WeaselTSF* service, ITfContext* context, bool menu)
      : service_(service), context_(context), menu_(menu) {}

  STDMETHODIMP QueryInterface(REFIID interface_id, void** object) override {
    if (!object)
      return E_POINTER;
    *object = nullptr;
    if (interface_id != IID_IUnknown && interface_id != IID_ITfEditSession)
      return E_NOINTERFACE;
    *object = static_cast<ITfEditSession*>(this);
    AddRef();
    return S_OK;
  }
  STDMETHODIMP_(ULONG) AddRef() override { return 2; }
  STDMETHODIMP_(ULONG) Release() override { return 1; }

  STDMETHODIMP DoEditSession(TfEditCookie cookie) override {
    try {
      com_ptr<ITfRange> range;
      Require(context_->GetStart(cookie, &range), "GetStart");
      com_ptr<ITfContextComposition> owner;
      Require(context_->QueryInterface(&owner), "ContextComposition");
      com_ptr<ITfCompositionSink> sink;
      Require(service_->QueryInterface(IID_ITfCompositionSink,
                                       reinterpret_cast<void**>(&sink)),
              "CompositionSink");
      com_ptr<ITfComposition> composition;
      Require(owner->StartComposition(cookie, range, sink, &composition),
              "StartComposition");
      Require(range->SetText(cookie, 0, L"\u526a\u8d34\u677f", 3), "SetText");
      RejectedEditContext rejected_context;
      service_->_pComposition = composition;
      service_->_pEditSessionContext = &rejected_context;
      service_->_SetMenuPreedit(menu_);
      Require(sink->OnCompositionTerminated(cookie, composition), "Terminate");
      WCHAR text[32] = {};
      ULONG count = 0;
      Require(range->GetText(cookie, 0, text, 32, &count), "GetText");
      passed = rejected_context.requests == 1 &&
          (menu_ ? count == 0 : std::wstring(text, count) == L"\u526a\u8d34\u677f");
      service_->_pEditSessionContext.Release();
      return passed ? S_OK : E_FAIL;
    } catch (const std::exception&) {
      return E_FAIL;
    }
  }

  bool passed = false;

 private:
  WeaselTSF* service_;
  com_ptr<ITfContext> context_;
  bool menu_;
};

int wmain(int argc, WCHAR** argv) {
  if (argc != 2)
    return 2;
  try {
    Require(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED), "CoInitializeEx");
    HMODULE module = LoadLibraryW(argv[1]);
    if (!module)
      throw std::runtime_error("LoadLibrary");
    using GetFactory = HRESULT(STDAPICALLTYPE*)(REFCLSID, REFIID, void**);
    auto get_factory = reinterpret_cast<GetFactory>(GetProcAddress(module, "DllGetClassObject"));
    if (!get_factory)
      throw std::runtime_error("DllGetClassObject");
    const CLSID service_id = {0x5ff6ad10, 0x5fcd, 0x4b90,
                             {0x9b, 0x5f, 0xf4, 0xff, 0x59, 0xdc, 0xb5, 0x9e}};
    com_ptr<IClassFactory> factory;
    Require(get_factory(service_id, IID_IClassFactory,
                        reinterpret_cast<void**>(&factory)), "ClassFactory");
    com_ptr<ITfThreadMgr> manager;
    Require(CoCreateInstance(CLSID_TF_ThreadMgr, nullptr, CLSCTX_INPROC_SERVER,
                             IID_ITfThreadMgr, reinterpret_cast<void**>(&manager)),
            "ThreadManager");
    TfClientId client = TF_CLIENTID_NULL;
    Require(manager->Activate(&client), "Activate test thread");
    for (bool menu : {true, false}) {
      com_ptr<ITfTextInputProcessorEx> processor;
      Require(factory->CreateInstance(nullptr, IID_ITfTextInputProcessorEx,
                                      reinterpret_cast<void**>(&processor)), "CreateInstance");
      auto service = static_cast<WeaselTSF*>(processor.p);
      service->_tfClientId = client;
      com_ptr<ITfDocumentMgr> document;
      Require(manager->CreateDocumentMgr(&document), "CreateDocumentMgr");
      com_ptr<ITfContext> context;
      TfEditCookie creation_cookie = TF_INVALID_EDIT_COOKIE;
      Require(document->CreateContext(client, 0, nullptr, &context, &creation_cookie), "CreateContext");
      Require(document->Push(context), "Push");
      CancellationSession session(service, context, menu);
      HRESULT session_result = E_FAIL;
      Require(context->RequestEditSession(client, &session,
                  TF_ES_SYNC | TF_ES_READWRITE, &session_result), "RequestEditSession");
      Require(session_result, "CancellationSession");
      if (!session.passed)
        return 1;
      std::cout << (menu ? "active menu description cleared despite rejected asynchronous edit" : "ordinary literal Clipboard text not cleared synchronously") << ": PASS\n";
      service->_pComposition.Release();
      service->_pEditSessionContext.Release();
      Require(document->Pop(TF_POPF_ALL), "Pop");
    }
    manager->Deactivate();
    std::cout << "TestMenuCancellation: PASS (isolated DLL, no Activate/IPC connection)\n";
    return 0;
  } catch (const std::exception& error) {
    std::cerr << error.what() << '\n';
    return 1;
  }
}
