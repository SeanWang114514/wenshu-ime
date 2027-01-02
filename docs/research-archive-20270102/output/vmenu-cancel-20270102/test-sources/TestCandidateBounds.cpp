#include "../WeaselUI/stdafx.h"
#include <WeaselUI.h>
#include "../WeaselUI/StandardLayout.h"
#include "../WeaselUI/GdiplusBlur.h"
#include <iostream>
#include "../WeaselUI/WeaselPanel.h"
#include "../WeaselUI/HorizontalLayout.h"

template <typename Tag, typename Tag::type Member>
struct PanelAccess {
  friend typename Tag::type Access(Tag) { return Member; }
};

#define PANEL_ACCESS(Name, Type) \
  struct Name##Tag { using type = Type; friend type Access(Name##Tag); }; \
  template struct PanelAccess<Name##Tag, &WeaselPanel::Name>;

using HighlightMethod = void (WeaselPanel::*)(CDCHandle&, const CRect&, const COLORREF&,
    const COLORREF&, const int&, const BackType&, const IsToRoundStruct&, const COLORREF&);
using CandidatesMethod = bool (WeaselPanel::*)(CDCHandle&, bool);
PANEL_ACCESS(_HighlightText, HighlightMethod)
PANEL_ACCESS(_DrawCandidates, CandidatesMethod)
PANEL_ACCESS(pDWR, weasel::PDWR WeaselPanel::*)
PANEL_ACCESS(dpiScaleLayout, float WeaselPanel::*)
PANEL_ACCESS(m_layout, weasel::Layout* WeaselPanel::*)
PANEL_ACCESS(m_candidateCount, BYTE WeaselPanel::*)
PANEL_ACCESS(m_istorepos, bool WeaselPanel::*)
#undef PANEL_ACCESS

int wmain(int argc, WCHAR** argv) {
  if (argc != 2)
    return 2;
  CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  for (int dpi : {96, 144, 192}) {
    weasel::UI ui;
    auto& style = ui.style();
    style.layout_type = weasel::UIStyle::LAYOUT_HORIZONTAL;
    style.inline_preedit = true;
    style.client_caps |= weasel::INLINE_PREEDIT_CAPABLE;
    style.font_face = style.label_font_face = style.comment_font_face = L"Microsoft YaHei UI";
    style.font_point = 15;
    style.label_font_point = style.comment_font_point = 12;
    style.margin_x = 12;
    style.margin_y = 10;
    style.border = 2;
    style.spacing = 12;
    style.candidate_spacing = 6;
    style.hilite_spacing = 4;
    style.hilite_padding_x = 7;
    style.hilite_padding_y = 3;
    style.round_corner = 9;
    style.round_corner_ex = 14;
    style.shadow_radius = 0;
    style.max_width = 1100;
    style.min_width = style.min_height = 0;
    style.back_color = style.candidate_back_color = 0xffffffff;
    style.hilited_candidate_back_color = style.hilited_candidate_border_color = 0xff141414;
    style.border_color = 0xffe9e9e7;
    style.candidate_text_color = 0xff141414;
    style.label_text_color = style.comment_text_color = 0xff8b8b87;
    style.hilited_candidate_text_color = 0xffffffff;
    style.hilited_label_text_color = style.hilited_comment_text_color = 0xffdddddd;
    style.candidate_shadow_color = style.hilited_candidate_shadow_color = 0;
    style.hilited_mark_color = 0;
    auto& context = ui.ctx();
    context.grid_cols = 2;
    context.grid_2d = 1;
    for (const WCHAR* text : {L"rr", L"Function description", L"Candidate three",
                              L"WS_TEST_032_PC_0101", L"WS_TEST_032_PHONE_0101", L"WS_TEST_BG_PC_2344"}) {
      context.cinfo.candies.emplace_back(text);
      context.cinfo.comments.emplace_back(L"");
      context.cinfo.labels.emplace_back(L"");
    }
    ui.status().composing = true;
    WeaselPanel panel(ui);
    auto resources = std::make_shared<weasel::DirectWriteResources>(style, dpi);
    panel.*Access(pDWRTag{}) = resources;
    panel.*Access(dpiScaleLayoutTag{}) = static_cast<float>(dpi) / 96;
    auto layout = new weasel::HorizontalLayout(style, context, ui.status(), resources);
    panel.*Access(m_layoutTag{}) = layout;
    panel.*Access(m_candidateCountTag{}) = 6;
    panel.*Access(m_istoreposTag{}) = false;
    CDCHandle dc = CreateCompatibleDC(nullptr);
    BITMAPINFO info = {};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = 2400;
    info.bmiHeader.biHeight = -900;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB;
    void* bits = nullptr;
    HBITMAP bitmap = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (!bitmap)
      return 1;
    HGDIOBJ previous = SelectObject(dc, bitmap);
    layout->DoLayout(dc, resources);
    CRect bounds = layout->GetContentRect();
    const int inset = (style.border * dpi / 96 + 1) / 2;
    CRect interior = bounds;
    interior.DeflateRect(inset, inset);
    GraphicsRoundRectPath clip(interior, style.round_corner_ex * dpi / 96 - inset);
    CRect overflow = bounds;
    overflow.InflateRect(20, 20);
    (panel.*Access(_HighlightTextTag{}))(dc, overflow, 0xff141414, 0, 0, BackType::CAND,
                         IsToRoundStruct(), 0xff141414);
    GdiFlush();
    Gdiplus::Bitmap pixels(bitmap, nullptr);
    int outside = 0;
    int dark = 0;
    const CSize size = layout->GetContentSize();
    for (int row = 0; row < size.cy; ++row) {
      for (int column = 0; column < size.cx; ++column) {
        Gdiplus::Color color;
        pixels.GetPixel(column, row, &color);
        if (color.GetR() >= 5 && color.GetR() < 80 && color.GetA() > 127) {
          ++dark;
          if (!clip.IsVisible(column, row))
            ++outside;
        }
      }
    }
    if (!dark || outside) {
      std::cerr << "bounds failure dpi=" << dpi << " dark=" << dark << " outside=" << outside << '\n';
      return 1;
    }
    ZeroMemory(bits, 2400 * 900 * 4);
    (panel.*Access(_HighlightTextTag{}))(dc, bounds, style.back_color, 0, style.round_corner_ex * dpi / 96,
                         BackType::BACKGROUND, IsToRoundStruct(), style.border_color);
    (panel.*Access(_DrawCandidatesTag{}))(dc, true);
    const RECT target = {0, 0, 2400, 900};
    if (FAILED(resources->pRenderTarget->BindDC(dc, &target)))
      return 1;
    resources->pRenderTarget->BeginDraw();
    (panel.*Access(_DrawCandidatesTag{}))(dc, false);
    if (FAILED(resources->pRenderTarget->EndDraw()))
      return 1;
    GdiFlush();
    Gdiplus::Bitmap result(2400, 900, 2400 * 4, PixelFormat32bppPARGB,
                           static_cast<BYTE*>(bits));
    std::unique_ptr<Gdiplus::Bitmap> cropped(result.Clone(0, 0, size.cx, size.cy,
                                                          PixelFormat32bppPARGB));
    const CLSID png = {0x557cf406, 0x1a04, 0x11d3,
                       {0x9a, 0x73, 0x00, 0x00, 0xf8, 0x1e, 0xf3, 0x2e}};
    const std::wstring path = std::wstring(argv[1]) + L"/candidate-background-" + std::to_wstring(dpi) + L".png";
    if (cropped->Save(path.c_str(), &png, nullptr) != Gdiplus::Ok)
      return 1;
    SelectObject(dc, previous);
    DeleteObject(bitmap);
    DeleteDC(dc);
    std::cout << "candidate bounds dpi=" << dpi << ": PASS (" << dark << " dark pixels, zero outside)\n";
  }
  return 0;
}
