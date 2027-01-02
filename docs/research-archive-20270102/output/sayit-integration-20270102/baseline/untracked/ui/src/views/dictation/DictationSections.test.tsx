import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { useMouseGestureStore } from "@/store/useMouseGestureStore";
import { GestureSection } from "./DictationSections";

const platform = vi.hoisted(() => ({ isWindows: true }));
vi.mock("@/lib/platform", async (importOriginal) => ({
  ...await importOriginal<typeof import("@/lib/platform")>(),
  get isWindows() { return platform.isWindows; },
}));
vi.mock("@/lib/tauri", async (importOriginal) => {
  const original = await importOriginal<typeof import("@/lib/tauri")>();
  return {
    ...original,
    cmd: async (name: string, payload: object) => name === original.CMD.listRunningApps
      ? [] : { ...useMouseGestureStore.getState().settings, ...payload },
  };
});

afterEach(() => {
  cleanup();
  platform.isWindows = true;
  useMouseGestureStore.setState(useMouseGestureStore.getInitialState());
});

it("支持仅开启连击时添加和删除全屏白名单，拒绝通配符与重复项", async () => {
  useMouseGestureStore.getState().hydrate({ ...useMouseGestureStore.getState().settings, rapidClickEnabled: true });
  render(<GestureSection />);
  fireEvent.click(screen.getByRole("button", { name: "管理（0）" }));
  const input = screen.getByLabelText("输入 .exe 文件名或完整路径");
  const add = screen.getByRole("button", { name: "添加" });
  fireEvent.change(input, { target: { value: "*.exe" } });
  expect(add.hasAttribute("disabled")).toBe(true);
  fireEvent.change(input, { target: { value: "Player.EXE" } });
  fireEvent.click(add);
  await waitFor(() => expect((input as HTMLInputElement).value).toBe(""));
  fireEvent.change(input, { target: { value: "player.exe" } });
  expect(add.hasAttribute("disabled")).toBe(true);
  fireEvent.click(screen.getByRole("button", { name: "移除 player.exe" }));
  await waitFor(() => expect(add.hasAttribute("disabled")).toBe(false));
  expect(screen.queryByText("player.exe")).toBeNull();
});

it("非 Windows 平台不显示全屏白名单", () => {
  platform.isWindows = false;
  useMouseGestureStore.getState().hydrate({ ...useMouseGestureStore.getState().settings, enabled: true });
  render(<GestureSection />);
  expect(screen.queryByText("全屏白名单")).toBeNull();
});
