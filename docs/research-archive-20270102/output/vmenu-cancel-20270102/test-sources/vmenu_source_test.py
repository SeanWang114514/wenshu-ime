from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


class VMenuSourceTests(unittest.TestCase):
    def test_server_marks_function_state_not_label_text(self):
        source = (ROOT / 'RimeWithWeasel/RimeWithWeasel.cpp').read_text(encoding='utf-8-sig')
        start = source.index('bool RimeWithWeaselHandler::_Respond(')
        response = source[start:]
        self.assertIn('ctx.preedit_is_menu=', response)
        self.assertIn('_IsVMenu(rime_api, session_id,', response)

    def test_termination_clears_menu_with_existing_write_cookie(self):
        source = (ROOT / 'WeaselTSF/Composition.cpp').read_text(encoding='utf-8-sig')
        start = source.index('STDAPI WeaselTSF::OnCompositionTerminated(')
        end = source.index('void WeaselTSF::_AbortComposition(', start)
        callback = source[start:end]
        self.assertIn('_menuPreedit && pComposition && _pComposition == pComposition', callback)
        self.assertLess(callback.index('_menuPreedit = false;'), callback.index('range->SetText('))
        self.assertLess(callback.index('range->SetText(ecWrite, 0, L"", 0)'), callback.index('_AbortComposition();'))

    def test_explicit_content_commit_resets_menu_state(self):
        source = (ROOT / 'WeaselTSF/Composition.cpp').read_text(encoding='utf-8-sig')
        start = source.index('STDMETHODIMP CInsertTextEditSession::DoEditSession(')
        end = source.index('BOOL WeaselTSF::_InsertText(', start)
        insertion = source[start:end]
        self.assertLess(insertion.index('pRange->SetText('), insertion.index('_SetMenuPreedit(false)'))
        self.assertLess(insertion.index('_SetMenuPreedit(false)'), insertion.index('pRange->Collapse('))
        self.assertIn('_SetMenuPreedit(_context->preedit_is_menu)', source)

    def test_exact_finalize_does_not_keep_menu_description(self):
        source = (ROOT / 'WeaselTSF/Composition.cpp').read_text(encoding='utf-8-sig')
        self.assertIn('_EndComposition(_pEditSessionContext, clear || _menuPreedit)', source)
        start = source.index('void WeaselTSF::_FinalizeComposition()')
        end = source.index('void WeaselTSF::_SetComposition(', start)
        self.assertIn('_menuPreedit = false;', source[start:end])

    def test_candidate_fill_and_border_stay_inside_panel(self):
        source = (ROOT / 'WeaselUI/WeaselPanel.cpp').read_text(encoding='utf-8-sig')
        start = source.index('void WeaselPanel::_HighlightText(')
        end = source.index('bool WeaselPanel::_DrawPreedit(', start)
        drawing = source[start:end]
        clip = drawing.index('g_back.SetClip(&clip, Gdiplus::CombineModeIntersect)')
        self.assertIn('type == BackType::CAND && NOT_FULLSCREENLAYOUT(m_style)', drawing)
        self.assertIn('bounds.DeflateRect(inset, inset)', drawing)
        self.assertLess(drawing.index('g_back.DrawImage('), clip)
        self.assertLess(clip, drawing.index('g_back.FillPath('))
        self.assertLess(clip, drawing.index('g_back.DrawPath('))


if __name__ == '__main__':
    unittest.main()
