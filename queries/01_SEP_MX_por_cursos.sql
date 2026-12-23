SELECT c.name                    AS curso,
       c.course_number           AS numero_curso,
       c.section_name            AS seccion,
       t.name                    AS termino,
       ihi.title                 AS title,
       (SELECT string_agg(ii.identifier, '; ' ORDER BY ii.identifier_ordinality)
          FROM folio_derived.instance_identifiers ii
         WHERE ii.instance_id = ihi.instance_id
           AND ii.identifier_type_name = 'ISBN')          AS isbn,
       ie.barcode                AS barcode,
       (SELECT string_agg(s.subjects, '; ' ORDER BY s.subjects_ordinality)
          FROM folio_derived.instance_subjects s
         WHERE s.instance_id = ihi.instance_id)           AS subjects,
       concat_ws(' ', ie.effective_call_number_prefix,
                      ie.effective_call_number,
                      ie.effective_call_number_suffix)    AS call_number,
       r.start_date::date        AS reserva_inicio,
       r.end_date::date          AS reserva_fin
FROM folio_courses.coursereserves_reserves__t r
JOIN folio_courses.coursereserves_courses__t c
  ON c.course_listing_id = r.course_listing_id
LEFT JOIN folio_courses.coursereserves_courselistings__t cl
  ON cl.id = r.course_listing_id
LEFT JOIN folio_courses.coursereserves_terms__t t
  ON t.id = cl.term_id
LEFT JOIN folio_derived.item_ext ie
  ON ie.item_id = r.item_id
LEFT JOIN folio_derived.items_holdings_instances ihi
  ON ihi.item_id = r.item_id
-- Solo términos vigentes (quite los dos guiones para activarlo):
-- WHERE t.end_date >= now()
ORDER BY c.name, c.section_name, ihi.title;
