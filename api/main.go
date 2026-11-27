package main

import (
	"context"
	"encoding/json"
	"log"
	"net/http"
	"os"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

type ComboResponse struct {
	Singles      []map[string]any `json:"single"`
	Compositions []map[string]any `json:"compositions"`
}

func main() {
	dbURL := os.Getenv("DATABASE_URL")
	if dbURL == "" {
		log.Fatal("DATABASE_URL not set")
	}
	pool, err := pgxpool.New(context.Background(), dbURL)
	if err != nil {
		log.Fatalf("Unable to connect to database: %v\n", err)
	}
	defer pool.Close()
	if err := pool.Ping(context.Background()); err != nil {
		log.Fatalf("database ping failed: %v", err)
	}

	mux := http.NewServeMux()
	mux.HandleFunc("GET /", getChar(pool))
	mux.HandleFunc("GET /countries", getCountries(pool))
	log.Fatal(http.ListenAndServe(":8080", withCORS(mux)))
}

func getCountries(pool *pgxpool.Pool) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		rows, err := pool.Query(context.Background(), "SELECT * FROM countries")
		if err != nil {
			log.Println("countries query:", err)
			http.Error(w, "Countries Query failed", http.StatusInternalServerError)
			return
		}
		results, err := pgx.CollectRows(rows, pgx.RowToMap)
		if err != nil {
			log.Println("countries collect rows:", err)
			http.Error(w, "Countries: CollectRows failed", http.StatusInternalServerError)
			return
		}
		if err := json.NewEncoder(w).Encode(results); err != nil {
			log.Println("countries encode:", err)
		}
	}
}

func getChar(pool *pgxpool.Pool) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		char := r.URL.Query().Get("char")
		country := r.URL.Query().Get("country")
		if char == "" || country == "" {
			errorMessage := "Missing Parameters:"
			if char == "" {
				errorMessage += " char"
			}
			if country == "" {
				errorMessage += " country"
			}
			http.Error(w, errorMessage, http.StatusBadRequest)
			return
		}
		singleRows, err := pool.Query(context.Background(), `
		SELECT layout.id, sk.key_code, base.character, combo.modify_opt_alt,
		combo.modify_shift, combo.modify_caps, combo.modify_ctrl, combo.modify_altgr,
		layout.native_name AS display_name
		FROM key_combos AS combo 
		JOIN characters AS out ON out.id = combo.output_char_id 
		JOIN keyboard_layouts AS layout ON layout.id = combo.keyboard_id 
		LEFT JOIN key_combos AS plain on plain.keyboard_id = combo.keyboard_id
		AND plain.key_code_id = combo.key_code_id
        AND NOT plain.modify_opt_alt
		AND NOT plain.modify_shift
		AND NOT plain.modify_caps
		AND NOT plain.modify_ctrl
		AND NOT plain.modify_altgr
		LEFT join characters AS base on base.id = plain.output_char_id
		JOIN countries as c ON c.id = layout.country_id
		JOIN standard_keys sk ON sk.id = combo.key_code_id
		LEFT JOIN key_dependencies kd ON kd.id = sk.enum_id
		WHERE out.character = $1 AND c.native_name = $2
		AND (kd.enum IS NULL OR kd.enum NOT IN ('jis', 'legacy', 'numpad'))
		AND NOT (combo.modify_caps AND EXISTS (
            SELECT 1
            FROM key_combos AS other
            WHERE other.keyboard_id    = combo.keyboard_id
            AND other.key_code_id    = combo.key_code_id
            AND other.output_char_id = combo.output_char_id
            AND other.modify_opt_alt = combo.modify_opt_alt
            AND other.modify_shift   = combo.modify_shift
            AND other.modify_ctrl    = combo.modify_ctrl
            AND other.modify_altgr   = combo.modify_altgr
            AND NOT other.modify_caps
            ))
            AND NOT (combo.modify_caps AND NOT combo.modify_shift AND EXISTS (
            SELECT 1
            FROM key_combos AS other
            WHERE other.keyboard_id = combo.keyboard_id
            AND other.key_code_id = combo.key_code_id
            AND other.output_char_id = combo.output_char_id
            AND other.modify_opt_alt = combo.modify_opt_alt
            AND other.modify_ctrl = combo.modify_ctrl
            AND other.modify_altgr = combo.modify_altgr
            AND NOT other.modify_caps
            AND other.modify_shift
            ));`, char, country)
		if err != nil {
			log.Printf("combos query (char=%q country=%q): %v", char, country, err)
			http.Error(w, "Key Combo query failed", http.StatusInternalServerError)
			return
		}
		singleResults, err := pgx.CollectRows(singleRows, pgx.RowToMap)
		if err != nil {
			log.Printf("combos: Collect rows (char=%q country=%q): %v", char, country, err)
			http.Error(w, "Key Combo: reading rows failed", http.StatusInternalServerError)
			return
		}
		compositions, err := pool.Query(context.Background(), `
		SELECT comp.id AS composition_id, layout.id AS layout_id, out.character AS output_char, 
		skey.key_code, base.character AS base_char, combo.modify_shift, combo.modify_caps, combo.modify_opt_alt, steps.step,
		layout.native_name AS display_name
		FROM key_combos AS combo 
		JOIN composition_steps AS steps ON steps.combo_id = combo.id 
    	JOIN compositions AS comp ON comp.id = steps.composition_id
        JOIN standard_keys AS skey ON skey.id = combo.key_code_id
		JOIN characters AS out ON out.id = comp.output_char_id 
		LEFT JOIN key_combos AS plain on plain.keyboard_id = combo.keyboard_id
        AND plain.key_code_id = combo.key_code_id
        AND NOT plain.modify_opt_alt
		AND NOT plain.modify_shift
		AND NOT plain.modify_caps
		AND NOT plain.modify_ctrl
		AND NOT plain.modify_altgr
		LEFT join characters AS base on base.id = plain.output_char_id
		JOIN keyboard_layouts AS layout ON layout.id = comp.keyboard_id 
		JOIN countries AS c ON c.id = layout.country_id
		WHERE out.character = $1 AND c.native_name = $2
		AND NOT EXISTS (
        SELECT 1
        FROM composition_steps AS s
        JOIN key_combos AS kc ON kc.id = s.combo_id
        JOIN standard_keys AS sk ON sk.id = kc.key_code_id
        JOIN key_dependencies AS kd2 ON kd2.id = sk.enum_id
        WHERE s.composition_id = comp.id
        AND (kd2.enum = 'jis' OR kd2.enum = 'legacy' OR kd2.enum = 'numpad')
        )
        AND NOT (
        EXISTS (
        SELECT 1
        FROM composition_steps AS s
        JOIN key_combos AS kc ON kc.id = s.combo_id
        WHERE s.composition_id = comp.id
        AND kc.modify_caps
        )
        AND EXISTS (
        SELECT 1
        FROM compositions AS twin
        WHERE twin.keyboard_id = comp.keyboard_id
        AND twin.output_char_id = comp.output_char_id
        AND twin.id <> comp.id
        AND NOT EXISTS (
        SELECT 1
        FROM composition_steps AS s
        JOIN key_combos AS kc ON kc.id = s.combo_id
        WHERE s.composition_id = twin.id
        AND kc.modify_caps
        )));`, char, country)
		if err != nil {
			log.Printf("compositions query (char=%q country=%q): %v", char, country, err)
			http.Error(w, "Composition query failed", http.StatusInternalServerError)
			return
		}
		compositionResults, err := pgx.CollectRows(compositions, pgx.RowToMap)
		if err != nil {
			log.Printf("compositions collect rows (char=%q country=%q): %v", char, country, err)
			http.Error(w, "Composition: reading rows failed", http.StatusInternalServerError)
			return
		}

		response := ComboResponse{
			Singles:      singleResults,
			Compositions: compositionResults,
		}

		if err := json.NewEncoder(w).Encode(response); err != nil {
			log.Println("response encode:", err)
			return
		}
	}
}

func withCORS(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Access-Control-Allow-Origin", "*")
		w.Header().Set("Access-Control-Allow-Methods", "GET, OPTIONS")
		w.Header().Set("Access-Control-Allow-Headers", "*")
		w.Header().Set("Content-type", "application/json")
		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		next.ServeHTTP(w, r)

	})
}
