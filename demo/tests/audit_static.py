#!/usr/bin/env python3

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "app"
KRW = ROOT.parent / "sources" / "krw"


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def main() -> None:
    project = read(ROOT / "SpringBoardInjector.xcodeproj" / "project.pbxproj")
    assert "PRODUCT_BUNDLE_IDENTIFIER = com.revealer.springboardinjector;" in project
    assert project.count("PRODUCT_NAME = SpringBoardInjector;") == 2
    assert "path = SpringBoardInjector.app;" in project
    assert "path = Demo.app;" not in project
    assert "DEVELOPMENT_TEAM" not in project
    assert "/Users/" not in project
    assert "../sources/krw" in project
    assert "../sources/kaslr" in project
    assert "kaslr_slide.c in Sources" in project
    assert "grabkernel.m in Sources" in project
    assert (KRW / "krw.m").is_file()

    runner = read(APP / "demo_run.m")
    targets = read(APP / "demo_target.m")
    lease = read(APP / "bulk_session_lease.m")
    interface = read(APP / "content_view.swift")
    for value in (
        "iPhone12,8",
        "24B156",
        "iPhone19,2",
        "24A446",
        "iPhone19,4",
        "24A94425",
        "24A94232",
    ):
        assert value in targets
    assert "RCDemoTargetUnsupported" in runner
    assert "krw_duo_remote_call" in runner
    assert "bulk_session.open" in lease
    assert "RemoteCallStatus" in interface
    assert "SpringBoardInjector.log" in runner
    assert "开始注入" in interface

    duo = read(APP / "remotecall" / "duo_milestone.m")
    offsets = read(APP / "remotecall" / "offsets_24a94425.h")
    for invariant in (
        "RCPrepareCrossProcessExceptionReply",
        "RCThreadInMachException",
        "no-ptrauth",
        "replaceable_same_boot=1",
        "krw_duo_remote_call",
        "restore=outer-run-loop",
        "24A446 final nested run loop is disabled",
    ):
        assert invariant in duo
    for value in ("0xfffffe000b7c8840", "0xfffffe000b87f948"):
        assert value in offsets

    print("PASS: project, exact-target guards, UI status and RemoteCall invariants")


if __name__ == "__main__":
    main()
