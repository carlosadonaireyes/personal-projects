# Ops Defense: Judicial Orders Pipeline MVP (empresa bancaria)

> **Nota:** caso técnico realizado para un proceso de selección en una empresa bancaria. Los datos fuente y de salida (`data/**/*.csv`) no se incluyen por confidencialidad; el esquema está documentado en [`data/raw/data_dictionary.md`](data/raw/data_dictionary.md).

This repository contains a Serverless-ready ETL pipeline and an Exploratory Data Analysis (EDA) environment designed to automate the processing of unstructured judicial orders. 

The architecture is built with a focus on **Asymmetric Risk Governance** (preventing false positives) and **Compute Optimization** (using Lazy Evaluation via Polars and C++ optimized string matching via RapidFuzz).

## 📁 Project Structure

```text
01_pipeline_ordenes_judiciales/
│
├── data/
│   ├── raw/                  # Source CSVs: customers, transactions, judicial_orders
│   └── output/               # Generated reports: audit_trail_oro.csv
│
├── notebooks/
│   └── eda_exploratory_data_analysis.ipynb  # EDA, Threshold Tuning & NLP Prototyping
│
├── src/
│   ├── __init__.py
│   └── pipeline.py           # Core Production ETL Script
│
├── .gitignore
├── requirements.txt          # Project dependencies
└── README.md                 # Setup and execution guide
```

## ⚙️ Prerequisites

* Python 3.9+
* VS Code (with Python and Jupyter extensions installed)

## 🚀 Installation & Setup

We strictly use a virtual environment to isolate project dependencies. Open your terminal at the root of the project and follow these steps:

### 1. Create and activate the virtual environment

```bash
# Create the environment
python3 -m venv venv

# Activate (MacOS/Linux)
source venv/bin/activate

# For Windows: venv\Scripts\activate
```

### 2. Install core dependencies

```bash
pip install --upgrade pip
pip install -r requirements.txt
```

## 📓 VS Code Jupyter Notebook Configuration

To ensure the Jupyter Notebook (`eda_exploratory_data_analysis.ipynb`) uses the isolated dependencies from our virtual environment, we must register the kernel manually:

### 1. Install and register the kernel
Ensure your `(venv)` is active in the terminal, then run:

```bash
# Install the Jupyter engine explicitly in the venv
pip install ipykernel

# Register this virtual environment as a visible Kernel for VS Code
python -m ipykernel install --user --name=venv_opsdefense --display-name "Python (Venv OpsDefense)"
```

### 2. Select the Kernel in VS Code

1. Open `notebooks/eda_exploratory_data_analysis.ipynb`.
2. Press `Cmd + Shift + P` (Mac) or `Ctrl + Shift + P` (Windows) to open the Command Palette.
3. Type and select: `Developer: Reload Window`.
4. Click on the Kernel selector in the top right corner of the notebook.
5. Click `Select Another Kernel...` -> `Jupyter Kernel`.
6. Select `Python (Venv OpsDefense)`.

## ▶️ How to Run the Project

The project is divided into two phases to demonstrate both analytical thinking and software engineering standards:

### Phase 1: The Lab (EDA & Threshold Tuning)
Open the Notebook to understand the Data-Driven decisions behind the architecture.

1. Run all cells in `eda_exploratory_data_analysis.ipynb`.
2. Review the transactional anomaly detection (Structuring/PLD).
3. Review the empirical justification for the 0.95 Fuzzy Matching threshold.

### Phase 2: The Factory (Production ETL)
Run the optimized, modularized pipeline to generate the final Audit Trail.

1. Open your terminal with the `(venv)` active.
2. Execute the orchestrator:

```bash
python src/pipeline.py
```

3. Check the `data/output/` folder for the generated `audit_trail_oro.csv` containing the final dispositions and PLD flags.

## 🛠️ Tech Stack

* **Polars**: Lazy evaluation data manipulation (Low memory footprint).
* **RapidFuzz**: High-performance C++ string matching (Entity Resolution).
* **Regex / NLP**: Cascade fallback extraction strategy.