# server/geofencing/models.py
"""
BERT regressors for geofence severity (0-1) and radius (metres).

The two fine-tuned DistilBERT models take about 530 MB with torch, so they load on the first
prediction and are dropped after ten idle minutes (see server/lazy_model.py). Importing this
module loads neither torch nor transformers.
"""
import logging
import pickle
from pathlib import Path

from ..lazy_model import LazyModel

logger = logging.getLogger(__name__)

BASE_DIR = Path(__file__).parent.parent.parent.absolute()
_BASE_MODEL = "distilbert-base-uncased"
_DEFAULT = (0.5, 500)


def _load():
    import torch
    import torch.nn as nn
    from transformers import DistilBertConfig, DistilBertModel, DistilBertTokenizerFast

    torch.set_num_threads(2)

    class BERTRegressor(nn.Module):
        """DistilBERT CLS embedding plus one-hot category, into one linear output."""

        def __init__(self, config, num_cat_features):
            super().__init__()
            # Built from the config: the fine-tuned weights replace every base weight anyway.
            self.bert = DistilBertModel(config)
            self.dropout = nn.Dropout(0.2)
            self.regressor = nn.Linear(768 + num_cat_features, 1)

        def forward(self, input_ids, attention_mask, cat_features=None):
            cls_embed = self.bert(input_ids=input_ids, attention_mask=attention_mask).last_hidden_state[:, 0, :]
            combined = torch.cat([cls_embed, cat_features], dim=1) if cat_features is not None else cls_embed
            return self.regressor(self.dropout(combined))

    cat_encoder, num_cat = None, 0
    encoder_path = BASE_DIR / "category_encoder.pkl"
    if encoder_path.exists():
        with open(encoder_path, "rb") as f:
            cat_encoder = pickle.load(f)
        num_cat = len(cat_encoder.categories_[0])

    tokenizer_dir = BASE_DIR / "severity_model_bert"
    tokenizer = DistilBertTokenizerFast.from_pretrained(str(tokenizer_dir) if tokenizer_dir.exists() else _BASE_MODEL)
    # distilbert-base-uncased's architecture is DistilBertConfig's default: no download needed.
    config = DistilBertConfig()

    def regressor(folder):
        model = BERTRegressor(config, num_cat)
        model.load_state_dict(torch.load(BASE_DIR / folder / "model_weights.pt", map_location="cpu", weights_only=True))
        return model.eval()

    return {
        "torch": torch,
        "tokenizer": tokenizer,
        "cat_encoder": cat_encoder,
        "num_cat": num_cat,
        "severity": regressor("severity_model_bert"),
        "radius": regressor("radius_model_bert"),
    }


class GeofencingModels:
    def __init__(self):
        self._models = LazyModel(_load, idle_s=600, name="geofence BERT models")

    @property
    def available(self) -> bool:
        """The fine-tuned weights are on disk, so predictions can run."""
        return all((BASE_DIR / d / "model_weights.pt").exists() for d in ("severity_model_bert", "radius_model_bert"))

    @property
    def is_loaded(self) -> bool:
        """The models are in memory right now."""
        return self._models.loaded

    def predict(self, text: str, category: str = "user_report"):
        """(severity 0-1, radius in metres) for a report; defaults when the models cannot run."""
        if not self.available:
            logger.warning("Geofence model weights missing, using defaults")
            return _DEFAULT
        try:
            m = self._models.get()
            torch = m["torch"]
            inputs = m["tokenizer"](text, return_tensors="pt", truncation=True, padding="max_length", max_length=128)
            try:
                cat = torch.tensor(m["cat_encoder"].transform([[category]]), dtype=torch.float32)
            except Exception:
                cat = torch.zeros((1, m["num_cat"]), dtype=torch.float32)
            with torch.no_grad():
                severity = float(m["severity"](inputs["input_ids"], inputs["attention_mask"], cat).item())
                radius = int(m["radius"](inputs["input_ids"], inputs["attention_mask"], cat).item())
            return min(max(severity, 0.0), 1.0), min(max(radius, 50), 10000)
        except Exception as e:
            logger.error(f"Prediction failed: {e}", exc_info=True)
            return _DEFAULT


# Global singleton instance
geofencing_models = GeofencingModels()
