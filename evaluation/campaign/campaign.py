"""Entry point: python evaluation/campaign/campaign.py <command> ..."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from croptimum_campaign.cli import main  # noqa: E402

if __name__ == "__main__":
    sys.exit(main())
