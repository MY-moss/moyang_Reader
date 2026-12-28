import { useEffect, useState } from "react";
import { translate, type Locale } from "./i18n";
import { storageLocationKey, type StorageKey } from "./storage-messages";
import { normalizePathKey } from "../../platform/path-key";
import {
  chooseStorageTarget,
  prepareStorageMove,
  startStorageMove,
  storageInfo,
  type StorageInfo,
  type StoragePlan,
} from "../../platform/storage-management";

export function StorageSettings({
  locale = "zh-CN",
  beforeRestart,
}: {
  locale?: Locale;
  beforeRestart?: () => Promise<void>;
}) {
  const t = (key: StorageKey) => translate(locale, key);
  const label = (item: { key: string; label: string }) => {
    const key = storageLocationKey(item.key);
    return locale === "en-US" && key ? t(key) : item.label;
  };
  const separator = locale === "en-US" ? "; " : "；";
  const [info, setInfo] = useState<StorageInfo | null>(null),
    [error, setError] = useState(""),
    [busy, setBusy] = useState(false);
  const [target, setTarget] = useState(""),
    [models, setModels] = useState(false),
    [plan, setPlan] = useState<StoragePlan | null>(null);
  const [starting, setStarting] = useState(false);
  const [category, setCategory] = useState("all");
  const size = (n: number) =>
    n >= 1024 ** 3 ? `${(n / 1024 ** 3).toFixed(2)} GB` : `${(n / 1024 ** 2).toFixed(1)} MB`;
  const run = async (task: () => Promise<void>) => {
    setError("");
    setBusy(true);
    try {
      await task();
    } catch (e) {
      setError(String(e));
      setStarting(false);
    } finally {
      setBusy(false);
    }
  };
  useEffect(() => {
    let active = true;
    void storageInfo()
      .then((v) => {
        if (active) setInfo(v);
      })
      .catch((e) => {
        if (active) setError(String(e));
      });
    return () => {
      active = false;
    };
  }, []);
  return (
    <section className="settings-section storage-settings" aria-label={t("storage.title")}>
      <h3>{t("storage.title")}</h3>
      <p>{t("storage.intro")}</p>
      {error && <p role="alert">{error}</p>}
      {!info && !error && <p role="status">{t("storage.loading")}</p>}
      {info && !info.native && <p>{t("storage.browser")}</p>}
      {info?.native && (
        <>
          {info.report && (
            <div className="storage-report" role={info.report.status === "error" ? "alert" : "status"}>
              <strong>{info.report.message}</strong>
              <p>{info.report.target}</p>
              {info.report.rollback_complete === false && <p>{t("storage.rollback")}</p>}
              {info.report.rollback_errors?.length ? <p>{info.report.rollback_errors.join(separator)}</p> : null}
              {info.report.retained?.length ? (
                <p>
                  {info.report.rollback_complete === false ? t("storage.keep") : t("storage.left")}
                  {info.report.retained.join(separator)}
                </p>
              ) : null}
            </div>
          )}
          <dl className="storage-locations">
            {info.locations.map((item) => (
              <div key={item.key}>
                <dt>
                  {label(item)}
                  <span>{size(item.bytes)}</span>
                </dt>
                <dd>{item.physical}</dd>
                {normalizePathKey(item.logical) !== normalizePathKey(item.physical) && (
                  <dd className="storage-alias">{t("storage.alias")}</dd>
                )}
              </div>
            ))}
          </dl>
          <div className="settings-actions">
            <button
              className="quiet-button"
              disabled={busy}
              onClick={() => void run(async () => setInfo(await storageInfo()))}
            >
              {t("storage.refresh")}
            </button>
            <button
              className="quiet-button"
              disabled={busy}
              onClick={() =>
                void run(async () => {
                  const chosen = await chooseStorageTarget();
                  if (chosen) {
                    setTarget(chosen);
                    setPlan(null);
                  }
                })
              }
            >
              {t("storage.choose")}
            </button>
          </div>
          <label className="settings-select-option">
            <span>{t("storage.scope")}</span>
            <select
              aria-label={t("storage.scope")}
              value={category}
              disabled={busy}
              onChange={(e) => {
                setCategory(e.target.value);
                setPlan(null);
              }}
            >
              <option value="all">{t("storage.all")}</option>
              {info.locations.map((p) => (
                <option key={p.key} value={p.key}>
                  {label(p)}
                </option>
              ))}
            </select>
          </label>
          <small>{t("storage.scopeNote")}</small>
          {target && (
            <div className="storage-move">
              <h4>{t("storage.target")}</h4>
              <p className="storage-path">{target}</p>
              {category === "all" && info.locations.some((p) => p.key === "models") && (
                <label className="settings-option">
                  <input
                    type="checkbox"
                    disabled={busy}
                    checked={models}
                    onChange={(e) => {
                      setModels(e.target.checked);
                      setPlan(null);
                    }}
                  />
                  <span>
                    <strong>{t("storage.models")}</strong>
                    <small>{t("storage.modelsNote")}</small>
                  </span>
                </label>
              )}
              <p>{t("storage.prepareNote")}</p>
              <button
                className="quiet-button"
                disabled={busy}
                onClick={() => void run(async () => setPlan(await prepareStorageMove(models, category)))}
              >
                {busy ? t("storage.checking") : t("storage.check")}
              </button>
              {plan && (
                <div className="storage-plan">
                  <p>
                    {t("storage.needed")} <strong>{size(plan.bytes)}</strong> · {t("storage.free")} {size(plan.free)}
                  </p>
                  <ul>
                    {plan.items.map((item) => (
                      <li key={item.key}>
                        {label(item)} → {item.key}
                      </li>
                    ))}
                  </ul>
                  <p>{t("storage.planNote")}</p>
                  <button
                    className="toolbar-button primary"
                    disabled={busy || !beforeRestart}
                    onClick={() =>
                      void run(async () => {
                        setStarting(true);
                        await beforeRestart?.();
                        await startStorageMove();
                      })
                    }
                  >
                    {t("storage.start")}
                  </button>
                </div>
              )}
            </div>
          )}
          <details className="storage-notes">
            <summary>{t("storage.notes")}</summary>
            <p>{t("storage.program").replace("{path}", () => info.program ?? "")}</p>
            <p>{t("storage.snapshots")}</p>
            <p>{t("storage.drive")}</p>
            <p>
              {info.externalModels
                ? t("storage.ollama").replace("{path}", () => info.externalModels ?? "")
                : t("storage.external")}
            </p>
          </details>
          {starting && (
            <div className="storage-working" role="status">
              <strong>{t("storage.starting")}</strong>
              <p>{t("storage.reopening")}</p>
            </div>
          )}
        </>
      )}
    </section>
  );
}
