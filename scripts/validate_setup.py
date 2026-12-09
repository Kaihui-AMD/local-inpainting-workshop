#!/usr/bin/env python3
import argparse
import json
from pathlib import Path

import requests


def main() -> int:
    parser = argparse.ArgumentParser(description="Validate the local inpainting setup.")
    parser.add_argument("--base-url", default="http://127.0.0.1:8188")
    parser.add_argument(
        "--workflow",
        default=str(Path(__file__).resolve().parents[1] / "workflow.json"),
    )
    args = parser.parse_args()

    workflow_path = Path(args.workflow)
    workflow = json.loads(workflow_path.read_text(encoding="utf-8"))
    object_info = requests.get(
        f"{args.base_url.rstrip('/')}/object_info",
        timeout=60,
    ).json()

    required_classes = sorted(
        {
            node["class_type"]
            for node in workflow.values()
            if isinstance(node, dict) and "class_type" in node
        }
    )
    missing = [name for name in required_classes if name not in object_info]

    if workflow.get("668", {}).get("inputs", {}).get("model") != "BEN2":
        raise SystemExit("workflow.json 未配置 BEN2 GPU 抠图模型")

    if missing:
        print("缺失的 ComfyUI 节点:")
        for name in missing:
            print(f"  - {name}")
        return 1

    print(f"工作流校验通过，共 {len(required_classes)} 类节点。")
    print("BEN2 GPU 工作流已启用。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
