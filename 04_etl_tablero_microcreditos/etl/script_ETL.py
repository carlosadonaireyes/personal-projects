# %%
import pandas as pd
import os
import json

# %%
# Paso 1: carga de archivos
ClientesMarca = pd.read_excel('ClientesMarca.xlsx', sheet_name=None)


# %%
df_RecomendadosMarca = pd.read_json('RecomendadosMarca.json')

# %%
# Separar contenido de cada hoja del excel: Transacciones, Clientes y Varios

df_Transacciones = ClientesMarca['Transacciones']
df_Clientes = ClientesMarca['Clientes']
df_Varios = ClientesMarca['Varios']

# %%


# %% [markdown]
# # Analisis exploratorio de datos

# %%
df_Clientes.head()

# %%
df_Transacciones.head()

# %%
df_Varios.head()

# %%
df_RecomendadosMarca.head()

# %% [markdown]
# ## Validación de registros nulos o vacios

# %%
df_RecomendadosMarca.count()

# %%
df_Clientes.count()

# %%
df_Transacciones.count()

# %%
df_Varios.count()

# %% [markdown]
# ## Validación de registros duplicados

# %%
df_Varios.isnull().sum()

# %%
df_Clientes.isnull().sum()

# %%
df_RecomendadosMarca.isnull().sum()

# %%
df_Transacciones.isnull().sum()

# %%


# %% [markdown]
# # Transformación de datos

# %%
# en la hoja "varios", la distribución no se puede utilizar de tal forma que dividire el contenido en 2 dataframes, uno con las sedes o zonas y el otro con el tipo de transaccion

df_Varios.head(12)

# %%
# por rango de filas

df_rango_filas_sede = df_Varios.iloc[0:3]

# %%
df_rango_filas_sede.head()

# %%
df_rango_filas_tipoTransaccion = df_Varios.iloc[4:9]

# %%
df_rango_filas_tipoTransaccion.head()

# %%
# renombrar columnas
df_rango_filas_tipoTransaccion = df_rango_filas_tipoTransaccion.rename(columns={'ID': 'TIPOTRX', 'SEDE': 'TipoPago'})

# %%
df_rango_filas_tipoTransaccion.head()

# %% [markdown]
# # Exportar conjuntos de datos en formato CSV para su procesamiento en Power BI

# %%
df_Transacciones.to_csv('salida/transacciones.csv', index=False)

# %%
df_Clientes.to_csv('salida/clientes.csv', index=False)

# %%
df_RecomendadosMarca.to_csv('salida/recomendadosMarca.csv', index=False)

# %%
df_rango_filas_tipoTransaccion.to_csv('salida/tipoTransaccion.csv', index=False)

# %%
df_rango_filas_sede.to_csv('salida/tipo_sede.csv', index=False)

# %%



