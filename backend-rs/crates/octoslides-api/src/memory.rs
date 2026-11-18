//! Long-term memory (the web's `octoslides_memory`, after Ananta): durable
//! facts about a user, structured by the model (no regex extraction). Every
//! active fact (the "spine") goes into the system prompt; a new value for a slot
//! supersedes the old fact, which is kept, and recent changes are shown to the
//! model as "was X, now Y". Facts remembered in the app are there on the web.

use serde::Serialize;
use sqlx::{PgPool, Row};

pub const PREDICATES: &[(&str, &str)] = &[
    ("brand_color", "a brand / school color (hex)"),
    ("font", "a font the user wants"),
    ("theme", "light or dark slides"),
    ("tone", "voice and tone (formal, playful…)"),
    ("audience", "who they usually present to"),
    ("organization", "their school, club or company"),
    ("language", "the language decks should be in"),
    ("title_style", "how titles should read (short, questions…)"),
    ("density", "how much text per slide"),
    ("logo", "a logo URL or description"),
    ("citation_style", "how sources are cited"),
    ("prefer", "something they like (one fact per thing)"),
    ("avoid", "something they do not want (one fact per thing)"),
];

/// Slots that hold many values: the object is part of the slot.
const MULTI: &[&str] = &["prefer", "avoid", "brand_color", "font"];
const MAX_FACTS: i64 = 60;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Fact {
    pub id: String,
    pub predicate: String,
    pub object: String,
    pub polarity: i16,
    pub note: Option<String>,
    pub source: String,
    pub created_at: String,
}

fn norm(s: &str) -> String {
    s.split_whitespace().collect::<Vec<_>>().join(" ").to_lowercase()
}

fn slot_of(predicate: &str, object: &str) -> String {
    if MULTI.contains(&predicate) {
        format!("{predicate}|{}", norm(object))
    } else {
        predicate.to_string()
    }
}

pub fn describe(predicate: &str, object: &str, polarity: i16) -> String {
    match predicate {
        "avoid" => format!("avoid {object}"),
        "prefer" => format!("likes {object}"),
        _ => format!("{}: {}{object}", predicate.replace('_', " "), if polarity < 0 { "not " } else { "" }),
    }
}

pub async fn active(pool: &PgPool, user_id: &str) -> Result<Vec<Fact>, sqlx::Error> {
    let rows = sqlx::query(
        "SELECT id::text AS id, predicate, object, polarity, note, source, created_at FROM octoslides_memory
          WHERE user_id = $1::uuid AND superseded_at IS NULL ORDER BY confirmed_at DESC LIMIT $2",
    )
    .bind(user_id)
    .bind(MAX_FACTS)
    .fetch_all(pool)
    .await?;
    Ok(rows
        .into_iter()
        .map(|r| Fact {
            id: r.get("id"),
            predicate: r.get("predicate"),
            object: r.get("object"),
            polarity: r.get("polarity"),
            note: r.get("note"),
            source: r.get("source"),
            created_at: r.get::<chrono::DateTime<chrono::Utc>, _>("created_at").to_rfc3339(),
        })
        .collect())
}

/// The always-on memory block for the system prompt ("" when there is nothing).
pub async fn block(pool: Option<&PgPool>, user_id: Option<&str>) -> String {
    let (Some(pool), Some(user_id)) = (pool, user_id) else { return String::new() };
    let facts = active(pool, user_id).await.unwrap_or_default();
    let changes = sqlx::query(
        "SELECT o.predicate, o.object AS old_object, o.polarity AS old_polarity, n.object AS new_object, n.polarity AS new_polarity
           FROM octoslides_memory o JOIN octoslides_memory n ON n.id = o.superseded_by
          WHERE o.user_id = $1::uuid AND o.superseded_at > now() - interval '60 days'
          ORDER BY o.superseded_at DESC LIMIT 5",
    )
    .bind(user_id)
    .fetch_all(pool)
    .await
    .unwrap_or_default();
    if facts.is_empty() && changes.is_empty() {
        return String::new();
    }
    let mut lines = vec![
        "# What you remember about this user".to_string(),
        "Apply these unless the current request says otherwise (the request wins; then update memory).".to_string(),
    ];
    for f in &facts {
        let note = f.note.as_deref().map(|n| format!(" ({n})")).unwrap_or_default();
        lines.push(format!("- {}{note}", describe(&f.predicate, &f.object, f.polarity)));
    }
    if !changes.is_empty() {
        lines.push("Recently changed (the newer one holds):".into());
        for c in changes {
            let p: String = c.get("predicate");
            lines.push(format!(
                "- was \"{}\", now \"{}\"",
                describe(&p, &c.get::<String, _>("old_object"), c.get("old_polarity")),
                describe(&p, &c.get::<String, _>("new_object"), c.get("new_polarity"))
            ));
        }
    }
    lines.join("\n")
}

pub enum Remembered {
    Stored,
    Confirmed,
    Replaced(String),
}

pub async fn remember(pool: &PgPool, user_id: &str, predicate: &str, object: &str, polarity: i16, note: Option<&str>, source: &str) -> Result<Remembered, String> {
    if !PREDICATES.iter().any(|(p, _)| *p == predicate) {
        return Err(format!("Unknown predicate \"{predicate}\". Use one of: {}.", PREDICATES.iter().map(|(p, _)| *p).collect::<Vec<_>>().join(", ")));
    }
    let object: String = object.split_whitespace().collect::<Vec<_>>().join(" ").chars().take(200).collect();
    if object.is_empty() {
        return Err("object is empty".into());
    }
    let polarity: i16 = if polarity == -1 { -1 } else { 1 };
    let slot = slot_of(predicate, &object);
    let note = note.map(str::trim).filter(|n| !n.is_empty()).map(|n| n.chars().take(300).collect::<String>());
    let e = |e: sqlx::Error| e.to_string();
    let mut tx = pool.begin().await.map_err(e)?;
    let current = sqlx::query("SELECT id::text AS id, object, polarity FROM octoslides_memory WHERE user_id = $1::uuid AND slot = $2 AND superseded_at IS NULL FOR UPDATE")
        .bind(user_id)
        .bind(&slot)
        .fetch_optional(&mut *tx)
        .await
        .map_err(e)?;
    if let Some(c) = &current {
        if norm(&c.get::<String, _>("object")) == norm(&object) && c.get::<i16, _>("polarity") == polarity {
            sqlx::query("UPDATE octoslides_memory SET confirmed_at = now(), note = COALESCE($2, note) WHERE id = $1::uuid")
                .bind(c.get::<String, _>("id"))
                .bind(&note)
                .execute(&mut *tx)
                .await
                .map_err(e)?;
            tx.commit().await.map_err(e)?;
            return Ok(Remembered::Confirmed);
        }
    }
    let new_id: String = sqlx::query_scalar(
        "INSERT INTO octoslides_memory (user_id, slot, predicate, object, polarity, note, source) VALUES ($1::uuid, $2, $3, $4, $5, $6, $7) RETURNING id::text",
    )
    .bind(user_id)
    .bind(&slot)
    .bind(predicate)
    .bind(&object)
    .bind(polarity)
    .bind(&note)
    .bind(source)
    .fetch_one(&mut *tx)
    .await
    .map_err(e)?;
    let result = if let Some(c) = current {
        sqlx::query("UPDATE octoslides_memory SET superseded_at = now(), superseded_by = $2::uuid WHERE id = $1::uuid")
            .bind(c.get::<String, _>("id"))
            .bind(&new_id)
            .execute(&mut *tx)
            .await
            .map_err(e)?;
        Remembered::Replaced(describe(predicate, &c.get::<String, _>("object"), c.get("polarity")))
    } else {
        // the spine stays bounded: the oldest unconfirmed facts drop out
        sqlx::query(
            "UPDATE octoslides_memory SET superseded_at = now() WHERE id IN (
               SELECT id FROM octoslides_memory WHERE user_id = $1::uuid AND superseded_at IS NULL ORDER BY confirmed_at DESC OFFSET $2)",
        )
        .bind(user_id)
        .bind(MAX_FACTS)
        .execute(&mut *tx)
        .await
        .map_err(e)?;
        Remembered::Stored
    };
    tx.commit().await.map_err(e)?;
    Ok(result)
}

pub async fn forget_fact(pool: &PgPool, user_id: &str, id: &str) -> bool {
    sqlx::query("UPDATE octoslides_memory SET superseded_at = now() WHERE id = $1::uuid AND user_id = $2::uuid AND superseded_at IS NULL RETURNING id")
        .bind(id)
        .bind(user_id)
        .fetch_optional(pool)
        .await
        .ok()
        .flatten()
        .is_some()
}

pub async fn forget_slot(pool: &PgPool, user_id: &str, predicate: &str, object: Option<&str>) -> u64 {
    let q = match object {
        Some(o) => sqlx::query("UPDATE octoslides_memory SET superseded_at = now() WHERE user_id = $1::uuid AND slot = $2 AND superseded_at IS NULL")
            .bind(user_id)
            .bind(slot_of(predicate, o)),
        None => sqlx::query("UPDATE octoslides_memory SET superseded_at = now() WHERE user_id = $1::uuid AND predicate = $2 AND superseded_at IS NULL")
            .bind(user_id)
            .bind(predicate.to_string()),
    };
    q.execute(pool).await.map(|r| r.rows_affected()).unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn slots_and_wording() {
        assert_eq!(slot_of("avoid", "  Stock  Photos "), "avoid|stock photos");
        assert_eq!(slot_of("tone", "playful"), "tone");
        assert_eq!(describe("theme", "dark", -1), "theme: not dark");
        assert_eq!(describe("brand_color", "EF4444", 1), "brand color: EF4444");
    }
}
