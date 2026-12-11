import polars as pl
import logging
import unidecode
import re
import os
from rapidfuzz import process, fuzz
from typing import Dict, Any

# ==========================================
# CONFIGURATION & GOVERNANCE
# ==========================================
logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s - %(levelname)s - %(message)s'
)
logger = logging.getLogger("OpsDefense")

# Business Risk Thresholds
AUTO_THRESHOLD = 0.95
REVIEW_THRESHOLD = 0.75

# Relative directory paths
BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DATA_RAW = os.path.join(BASE_DIR, 'data', 'raw')
DATA_OUT = os.path.join(BASE_DIR, 'data', 'output')

# ==========================================
# MODULE 1: EXTRACTION (NLP + REGEX)
# ==========================================
def extract_entities(text: str) -> Dict[str, Any]:
    """Extracts RFC, CURP, and Name using a cascade approach (Regex -> LLM)."""
    if not isinstance(text, str) or not text.strip():
        return {"sujetos": [], "accion": "unknown", "rfc": None, "curp": None}
    
    text_upper = text.upper()
    
    # 1. Deterministic (Regex)
    rfc_match = re.search(r'\b([A-Z&Ñ]{3,4}\d{6}[A-Z\d]{3})\b', text_upper)
    curp_match = re.search(r'\b([A-Z]{4}\d{6}[HM][A-Z]{5}[A-Z\d]\d)\b', text_upper)
    
    # 2. Probabilistic (Mock LLM)
    # In production: Here goes your call to openai.ChatCompletion.create(...)
    # For the local MVP, we use a basic heuristic simulating the AI:
    extracted_name = None
    if "NOMBRE DE " in text_upper:
        # Extracts heuristically to simulate the LLM output
        parts = text_upper.split("NOMBRE DE ")
        extracted_name = parts[1].split(" CON ")[0].strip()
        
    accion = "freeze" if "ASEGURAMIENTO" in text_upper or "BLOQUEO" in text_upper else "info"
    if "DESBLOQUEO" in text_upper: accion = "unfreeze"
    
    return {
        "sujeto": extracted_name,
        "accion": accion,
        "rfc": rfc_match.group(1) if rfc_match else None,
        "curp": curp_match.group(1) if curp_match else None
    }

# ==========================================
# MODULE 2: ENTITY RESOLUTION (MATCHING)
# ==========================================
def resolve_entity(order_data: Dict[str, Any], customers_df: pl.DataFrame) -> Dict[str, Any]:
    """Deterministic and fuzzy matching to find the correct customer."""
    
    # Fast Track: RFC
    if order_data["rfc"]:
        match = customers_df.filter(pl.col("rfc_clean") == order_data["rfc"])
        if match.height > 0:
            return {"customer_id": match[0, "customer_id"], "score": 1.0, "type": "Exact_RFC"}
            
    # Fast Track: CURP
    if order_data["curp"]:
        match = customers_df.filter(pl.col("curp_clean") == order_data["curp"])
        if match.height > 0:
            return {"customer_id": match[0, "customer_id"], "score": 1.0, "type": "Exact_CURP"}

    # Complex Track: Fuzzy Match by Name
    sujeto = order_data["sujeto"]
    if sujeto:
        nombres = customers_df["name_clean"].to_list()
        ids = customers_df["customer_id"].to_list()
        
        best_match = process.extractOne(sujeto, nombres, scorer=fuzz.WRatio)
        if best_match:
            matched_name, score, index = best_match
            normalized_score = round(score / 100.0, 4)
            return {"customer_id": ids[index], "score": normalized_score, "type": "Fuzzy_Name"}
            
    return {"customer_id": None, "score": 0.0, "type": "No_Data"}

# ==========================================
# MAIN ORCHESTRATOR (ETL)
# ==========================================
def run_pipeline():
    logger.info("Starting ETL Pipeline - Ops Defense")
    os.makedirs(DATA_OUT, exist_ok=True)
    
    try:
        # 1. INGESTION (Bronze Layer)
        logger.info("Ingesting data...")
        customers_lazy = pl.scan_csv(os.path.join(DATA_RAW, "customers.csv"))
        transactions_lazy = pl.scan_csv(os.path.join(DATA_RAW, "transactions.csv"))
        orders_df = (
            pl.read_csv(os.path.join(DATA_RAW, "judicial_orders.csv"))
            .with_columns(pl.col("received_ts").str.to_datetime())
            .sort("received_ts") # Critical rule: Chronological Order
        )
        
        # 2. TRANSFORMATION (Silver Layer)
        logger.info("Processing Silver Layer (Homologation and AML)...")
        # UDF to clean names
        def clean_str(s): return unidecode.unidecode(s).upper().strip() if s else None
        clean_expr = pl.col("full_name").map_elements(clean_str, return_dtype=pl.String)
        
        # Structuring Detection (AML/PLD)
        structuring_flags = (
            transactions_lazy
            .filter((pl.col("txn_type") == "deposit_cash") & 
                    (pl.col("amount_mxn") >= 9000) & (pl.col("amount_mxn") < 10000))
            .group_by("customer_id")
            .agg(pl.len().alias("count"))
            .filter(pl.col("count") >= 3)
            .with_columns(pl.lit(True).alias("pld_flag"))
            .select(["customer_id", "pld_flag"])
        )
        
        # Standardized customers
        customers_silver = (
            customers_lazy
            .with_columns([
                clean_expr.alias("name_clean"),
                pl.col("rfc").str.replace_all(r"\s+", "").alias("rfc_clean"),
                pl.col("curp").str.replace_all(r"\s+", "").alias("curp_clean")
            ])
            .join(structuring_flags, on="customer_id", how="left")
            .with_columns(pl.col("pld_flag").fill_null(False))
            .collect() # Loaded into memory for matching
        )
        
        # 3. ORDER FLOW EXECUTION (Gold Layer)
        logger.info("Processing orders and applying decision matrix...")
        resultados_oro = []
        
        for row in orders_df.to_dicts():
            # NLP Extraction
            entidades = extract_entities(row.get("raw_text_es", ""))
            
            # Entity Resolution
            match = resolve_entity(entidades, customers_silver)
            
            # Asymmetric Decision Matrix
            disposition = "No_Match"
            if match["score"] >= AUTO_THRESHOLD:
                disposition = "Auto_Act"
            elif match["score"] >= REVIEW_THRESHOLD:
                disposition = "Human_Review"
                
            # Retrieve AML/PLD flag for the Audit Trail
            cliente_pld = False
            if match["customer_id"]:
                cliente_df = customers_silver.filter(pl.col("customer_id") == match["customer_id"])
                if cliente_df.height > 0:
                    cliente_pld = cliente_df[0, "pld_flag"]
            
            resultados_oro.append({
                "order_id": row["order_id"],
                "accion": entidades["accion"],
                "customer_id_matched": match["customer_id"],
                "match_type": match["type"],
                "match_score": match["score"],
                "disposition": disposition,
                "pld_structuring_flag": cliente_pld
            })
            
        # 4. LOAD (Output)
        output_df = pl.DataFrame(resultados_oro)
        out_path = os.path.join(DATA_OUT, "audit_trail_oro.csv")
        output_df.write_csv(out_path)
        logger.info(f"Pipeline completed. Results exported to: {out_path}")
        
    except Exception as e:
        logger.error(f"Critical pipeline failure: {str(e)}")
        raise

if __name__ == "__main__":
    run_pipeline()