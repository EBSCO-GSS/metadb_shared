--metadb:function totais_acervo_mec
DROP FUNCTION IF EXISTS totais_acervo_mec;
CREATE OR REPLACE FUNCTION totais_acervo_mec(
    p_library_code_1 text default '',
    p_library_code_2 text default '',
    p_items_material_type_1 text default '',
    p_items_material_type_2 text default '',
    p_instance_status_1 text default '',
    p_instance_status_2 text default '',
    p_items_status_1 text default '',
    p_items_status_2 text default '',
    p_instances_initial_acquisition_date text default '',
    p_instances_final_acquisition_date text default '',
    p_department_code text default '',
    p_course_code text default '',
    p_year text default '',
    p_semester text default '',
    p_period text default ''
)
RETURNS TABLE (
    nome_biblioteca text,
    nome_curso text,
    ano text,
    semestre text,
    descricao text,
    quantidade_total_de_exemplares bigint,
    quantidade_de_exemplares_por_plano_de_ensino bigint,
    quantidade_de_emprestimos bigint
)
AS $$
WITH department_temp AS ( -- Filtro Curso
    SELECT id, name, description
    FROM folio_courses.coursereserves_departments__t__
    WHERE __current = true
    AND (
        p_department_code IS NULL OR trim(p_department_code) = ''
        OR id = p_department_code::uuid
    )
),
total_itens_temp AS ( -- Total de Itens/Exemplares físicos por Biblioteca (exclui Electronic resource)
    SELECT holdingsrecordid, effectivelocationid, COUNT(*) AS total
    FROM folio_inventory.item
    WHERE __current = true
    AND materialtypeid <> '9da6eee1-5000-4274-9099-3dd328638672' -- "Electronic resource"
    GROUP BY holdingsrecordid, effectivelocationid
),
total_emprestimos_itens_bib_temp AS ( -- Total de Empréstimos dos Itens da Biblioteca do Plano de Ensino
    SELECT 
        li.current_item_effective_location_id,
        li.holdings_record_id,
        COUNT(li.loan_id) AS total_emprestimos
    FROM folio_derived.loans_items AS li
    WHERE li.current_item_effective_location_id IS NOT NULL
    AND li.loan_date IS NOT NULL
    GROUP BY li.current_item_effective_location_id, li.holdings_record_id
),
data_aquisicao_temp AS ( -- Consulta a data de Aquisição e Status PAGO
    SELECT DISTINCT 
        jsonb_extract_path_text(inv.jsonb,'paymentDate')::date AS data_de_aquisicao,
        iext.item_id
    FROM folio_derived.finance_transaction_invoices AS inv_fund
    LEFT JOIN folio_invoice.invoices AS inv ON inv_fund.invoice_id = inv.id
    LEFT JOIN folio_derived.po_lines_details_subscription AS pol ON inv_fund.po_line_id::uuid = pol.pol_id
    LEFT JOIN folio_derived.po_instance AS ie ON pol.pol_id = ie.po_line_id
    LEFT JOIN folio_inventory.holdings_record__t__ AS ho_pol ON ho_pol.instance_id = ie.pol_instance_id
    LEFT JOIN folio_derived.item_ext AS iext ON iext.holdings_record_id = ho_pol.id
    WHERE inv.__current = true
    AND ho_pol.__current = true
    AND translate(LOWER(trim(jsonb_extract_path_text(inv.jsonb,'status'))), 'áéíóúâêîôûãõçàèìòùäëïöü', 'aeiouaeiouaocaeeiouaeiou') = 'paid'
    AND jsonb_extract_path_text(inv.jsonb,'paymentDate')::date IS NOT NULL
    AND jsonb_extract_path_text(inv.jsonb,'paymentDate')::date BETWEEN COALESCE(NULLIF(trim(p_instances_initial_acquisition_date),''),'2000-01-01')::date AND COALESCE(NULLIF(trim(p_instances_final_acquisition_date),''),'2090-01-01')::date
    AND ie.pol_instance_id IS NOT NULL
    AND iext.item_id IS NOT NULL
    AND iext.barcode IS NOT NULL
),
base_plano_ensino AS ( -- Base filtrada com as mesmas regras de negócio do rel_planoensino_01
    SELECT DISTINCT
        lib.name::text AS nome_biblioteca,
        dept.description::text AS nome_curso,
        ((regexp_match(ter.name, 'Letivo:\s*(\d{4})', 'i'))[1])::text AS ano,
        ((regexp_match(ter.name, 'Semestre:\s*(\d+)', 'i'))[1])::text AS semestre,
        CASE 
            WHEN LOWER(trim(split_part(loant.name::text, '-', 2))) LIKE '%básica%' 
              OR LOWER(trim(split_part(loant.name::text, '-', 2))) LIKE '%basica%' THEN 'Bibliografia Básica'
            WHEN LOWER(trim(split_part(loant.name::text, '-', 2))) LIKE '%complementar%' THEN 'Bibliografia Complementar'
            ELSE COALESCE(NULLIF(trim(split_part(loant.name::text, '-', 2)), ''), 'Outras')
        END AS tipo_bibliografia,
        inst.id AS instance_id,
        ho.id AS holdings_id,
        cl.location_id AS course_location_id,
        item.id AS item_id,
        COALESCE(total_itens.total, 0) AS total_itens_na_bib,
        COALESCE(total_emprestimos_todos_itens_bib.total_emprestimos, 0) AS total_emprestimos_itens_na_bib
    FROM folio_courses.coursereserves_courses__t__ c
    INNER JOIN department_temp dept ON c.department_id = dept.id
    LEFT JOIN folio_courses.coursereserves_courselistings__t__ cl ON c.course_listing_id = cl.id
    LEFT JOIN folio_inventory.location__t__ loc ON cl.location_id = loc.id
    LEFT JOIN folio_inventory.loclibrary__t__ lib ON loc.library_id = lib.id
    LEFT JOIN folio_courses.coursereserves_terms__t__ ter ON cl.term_id = ter.id
    LEFT JOIN folio_courses.coursereserves_reserves res ON cl.id = res.courselistingid
    LEFT JOIN folio_inventory.item item ON jsonb_extract_path_text(res.jsonb::jsonb,'itemId')::uuid = jsonb_extract_path_text(item.jsonb::jsonb,'id')::uuid
    LEFT JOIN folio_inventory.material_type mt ON item.materialtypeid = mt.id
    LEFT JOIN folio_inventory.holdings_record__t__ ho ON jsonb_extract_path_text(item.jsonb::jsonb,'holdingsRecordId')::uuid = ho.id
    LEFT JOIN folio_inventory.instance inst ON ho.instance_id = inst.id
    LEFT JOIN folio_inventory.loan_type__t__ loant ON jsonb_extract_path_text(res.jsonb::jsonb,'temporaryLoanTypeId')::uuid = loant.id
    LEFT JOIN folio_inventory.instance_status__t__ status_inst ON jsonb_extract_path_text(inst.jsonb::jsonb,'statusId')::uuid = status_inst.id
    LEFT JOIN data_aquisicao_temp acq ON item.id = acq.item_id
    LEFT JOIN LATERAL (
        SELECT total
        FROM total_itens_temp AS total_itens
        WHERE total_itens.holdingsrecordid = ho.id
        AND total_itens.effectivelocationid = cl.location_id
        AND ho.effective_location_id = total_itens.effectivelocationid
        ORDER BY total DESC
        LIMIT 1
    ) AS total_itens ON true
    LEFT JOIN LATERAL (
        SELECT total_emprestimos
        FROM total_emprestimos_itens_bib_temp AS total_empr_itens_bib
        WHERE total_empr_itens_bib.holdings_record_id = ho.id
        AND total_empr_itens_bib.current_item_effective_location_id = cl.location_id
        AND ho.effective_location_id = total_empr_itens_bib.current_item_effective_location_id
        LIMIT 1
    ) AS total_emprestimos_todos_itens_bib ON true
    WHERE
        c.__current = true
        AND cl.__current = true
        AND loc.__current = true
        AND lib.__current = true
        AND ter.__current = true
        AND res.__current = true
        AND item.__current = true
        AND mt.__current = true
        AND ho.__current = true
        AND inst.__current = true
        AND loant.__current = true
        AND status_inst.__current = true
        AND jsonb_extract_path_text(inst.jsonb::jsonb,'title') IS NOT NULL
        AND ((regexp_match(ter.name, 'Letivo:\s*(\d{4})', 'i'))[1]) IS NOT NULL
        -- Filtro Ano
        AND (
            COALESCE(trim(p_year), '') = ''
            OR ((regexp_match(ter.name, 'Letivo:\s*(\d{4})', 'i'))[1])::INTEGER = trim(p_year)::INTEGER
        )
        -- Filtro Semestre
        AND (
            COALESCE(trim(p_semester), '') = ''
            OR ((regexp_match(ter.name, 'Semestre:\s*(\d+)', 'i'))[1])::INTEGER = trim(p_semester)::INTEGER
        )
        -- Filtro Período
        AND (
            COALESCE(trim(p_period), '') = ''
            OR ((regexp_match(ter.name, 'p[eéêí]ríodo:\s*(\d+)', 'i'))[1])::INTEGER = trim(p_period)::INTEGER
        )
        -- Filtro Data de Aquisição
        AND (p_instances_initial_acquisition_date IS NULL OR trim(p_instances_initial_acquisition_date) = '' OR acq.data_de_aquisicao IS NOT NULL)
        AND (p_instances_final_acquisition_date IS NULL OR trim(p_instances_final_acquisition_date) = '' OR acq.data_de_aquisicao IS NOT NULL)
        -- Filtro Disciplina
        AND (
            p_course_code IS NULL OR trim(p_course_code) = '' 
            OR replace(translate(LOWER(c.course_number), 'áéíóúâêîôûãõçàèìòùäëïöü', 'aeiouaeiouaocaeeiouaeiou'), ' ', '') = replace(translate(LOWER(p_course_code), 'áéíóúâêîôûãõçàèìòùäëïöü', 'aeiouaeiouaocaeeiouaeiou'), ' ', '')
        )
        -- Filtro Tipo de Material
        AND (
            (COALESCE(trim(p_items_material_type_1), '') = '' AND COALESCE(trim(p_items_material_type_2), '') = '')
            OR (
                replace(translate(LOWER(jsonb_extract_path_text(mt.jsonb,'name')), 'áéíóúâêîôûãõçàèìòùäëïöü', 'aeiouaeiouaocaeeiouaeiou'), ' ', '') = replace(translate(LOWER(p_items_material_type_1), 'áéíóúâêîôûãõçàèìòùäëïöü', 'aeiouaeiouaocaeeiouaeiou'), ' ', '')
                OR replace(translate(LOWER(jsonb_extract_path_text(mt.jsonb,'name')), 'áéíóúâêîôûãõçàèìòùäëïöü', 'aeiouaeiouaocaeeiouaeiou'), ' ', '') = ANY(regexp_split_to_array(replace(translate(LOWER(p_items_material_type_2), 'áéíóúâêîôûãõçàèìòùäëïöü', 'aeiouaeiouaocaeeiouaeiou'), ' ', ''), '\s*,\s*'))
            )
        )
        -- Filtro Situação do Acervo (Instance Status)
        AND (
            (COALESCE(trim(p_instance_status_1), '') = '' AND COALESCE(trim(p_instance_status_2), '') = '')
            OR (
                replace(translate(LOWER(status_inst.code), 'áéíóúâêîôûãõçàèìòùäëïöü', 'aeiouaeiouaocaeeiouaeiou'), ' ', '') = replace(translate(LOWER(p_instance_status_1), 'áéíóúâêîôûãõçàèìòùäëïöü', 'aeiouaeiouaocaeeiouaeiou'), ' ', '')
                OR replace(translate(LOWER(status_inst.code), 'áéíóúâêîôûãõçàèìòùäëïöü', 'aeiouaeiouaocaeeiouaeiou'), ' ', '') = ANY(regexp_split_to_array(replace(translate(LOWER(p_instance_status_2), 'áéíóúâêîôûãõçàèìòùäëïöü', 'aeiouaeiouaocaeeiouaeiou'), ' ', ''), '\s*,\s*'))
            )
        )
        -- Filtro Situação do Exemplar (Item Status)
        AND (
            (COALESCE(trim(p_items_status_1), '') = '' AND COALESCE(trim(p_items_status_2), '') = '')
            OR (
                replace(translate(LOWER(jsonb_extract_path_text(item.jsonb, 'status', 'name')), 'áéíóúâêîôûãõçàèìòùäëïöü', 'aeiouaeiouaocaeeiouaeiou'), ' ', '') = replace(translate(LOWER(p_items_status_1), 'áéíóúâêîôûãõçàèìòùäëïöü', 'aeiouaeiouaocaeeiouaeiou'), ' ', '')
                OR replace(translate(LOWER(jsonb_extract_path_text(item.jsonb, 'status', 'name')), 'áéíóúâêîôûãõçàèìòùäëïöü', 'aeiouaeiouaocaeeiouaeiou'), ' ', '') = ANY(regexp_split_to_array(replace(translate(LOWER(p_items_status_2), 'áéíóúâêîôûãõçàèìòùäëïöü', 'aeiouaeiouaocaeeiouaeiou'), ' ', ''), '\s*,\s*'))
            )
        )
        -- Filtro Biblioteca (Library Code)
        AND (
            (COALESCE(trim(p_library_code_1), '') = '' AND COALESCE(trim(p_library_code_2), '') = '')
            OR (
                replace(translate(LOWER(lib.code), 'áéíóúâêîôûãõçàèìòùäëïöü', 'aeiouaeiouaocaeeiouaeiou'), ' ', '') = replace(translate(LOWER(p_library_code_1), 'áéíóúâêîôûãõçàèìòùäëïöü', 'aeiouaeiouaocaeeiouaeiou'), ' ', '')
                OR replace(translate(LOWER(lib.code), 'áéíóúâêîôûãõçàèìòùäëïöü', 'aeiouaeiouaocaeeiouaeiou'), ' ', '') = ANY(regexp_split_to_array(replace(translate(LOWER(p_library_code_2), 'áéíóúâêîôûãõçàèìòùäëïöü', 'aeiouaeiouaocaeeiouaeiou'), ' ', ''), '\s*,\s*'))
            )
        )
),
cabecalho_info AS ( -- Consolida metadados de cabeçalho conforme os filtros aplicados
    SELECT
        COALESCE(NULLIF(string_agg(DISTINCT nome_biblioteca, ' | '), ''), 'Todas') AS nome_biblioteca,
        COALESCE(NULLIF(string_agg(DISTINCT nome_curso, ' | '), ''), 'Todos') AS nome_curso,
        COALESCE(NULLIF(string_agg(DISTINCT ano, ', '), ''), COALESCE(NULLIF(trim(p_year), ''), 'Todos')) AS ano,
        COALESCE(NULLIF(string_agg(DISTINCT semestre, ', '), ''), COALESCE(NULLIF(trim(p_semester), ''), 'Todos')) AS semestre
    FROM base_plano_ensino
),
agrupado_holdings_bib AS ( -- Evita duplicidade na soma consolidada quando um mesmo título aparece em mais de uma disciplina
    SELECT DISTINCT
        tipo_bibliografia,
        holdings_id,
        course_location_id,
        total_itens_na_bib,
        total_emprestimos_itens_na_bib
    FROM base_plano_ensino
),
totais_bib_por_categoria AS (
    SELECT 
        tipo_bibliografia,
        SUM(total_itens_na_bib)::bigint AS qtd_total_exemplares,
        SUM(total_emprestimos_itens_na_bib)::bigint AS qtd_emprestimos
    FROM agrupado_holdings_bib
    GROUP BY tipo_bibliografia
),
consolidado AS (
    SELECT 
        b.tipo_bibliografia AS categoria,
        COUNT(DISTINCT b.instance_id)::bigint AS total_titulos,
        COALESCE(MAX(t.qtd_total_exemplares), 0)::bigint AS qtd_total_exemplares,
        COALESCE(MAX(t.qtd_total_exemplares), 0)::bigint AS qtd_exemplares_plano_ensino,
        COALESCE(MAX(t.qtd_emprestimos), 0)::bigint AS qtd_emprestimos
    FROM base_plano_ensino b
    LEFT JOIN totais_bib_por_categoria t ON b.tipo_bibliografia = t.tipo_bibliografia
    GROUP BY b.tipo_bibliografia
),
metricas AS (
    SELECT
        COALESCE(SUM(CASE WHEN categoria = 'Bibliografia Básica' THEN qtd_total_exemplares END), 0)::bigint AS basica_ex_total,
        COALESCE(SUM(CASE WHEN categoria = 'Bibliografia Básica' THEN qtd_exemplares_plano_ensino END), 0)::bigint AS basica_ex_pe,
        COALESCE(SUM(CASE WHEN categoria = 'Bibliografia Básica' THEN qtd_emprestimos END), 0)::bigint AS basica_emp,
        COALESCE(SUM(CASE WHEN categoria = 'Bibliografia Básica' THEN total_titulos END), 0)::bigint AS basica_titulos,
        COALESCE(SUM(CASE WHEN categoria = 'Bibliografia Complementar' THEN qtd_total_exemplares END), 0)::bigint AS comp_ex_total,
        COALESCE(SUM(CASE WHEN categoria = 'Bibliografia Complementar' THEN qtd_exemplares_plano_ensino END), 0)::bigint AS comp_ex_pe,
        COALESCE(SUM(CASE WHEN categoria = 'Bibliografia Complementar' THEN qtd_emprestimos END), 0)::bigint AS comp_emp,
        COALESCE(SUM(CASE WHEN categoria = 'Bibliografia Complementar' THEN total_titulos END), 0)::bigint AS comp_titulos,
        COALESCE(SUM(qtd_total_exemplares), 0)::bigint AS geral_ex_total,
        COALESCE(SUM(qtd_exemplares_plano_ensino), 0)::bigint AS geral_ex_pe,
        COALESCE(SUM(qtd_emprestimos), 0)::bigint AS geral_emp,
        COALESCE(SUM(total_titulos), 0)::bigint AS geral_titulos
    FROM consolidado
),
linhas_finais AS (
    SELECT 1 AS ordem, 'Total geral de exemplares por Unidade de Informação:'::text AS descricao, geral_ex_total AS quantidade_total_de_exemplares, geral_ex_pe AS quantidade_de_exemplares_por_plano_de_ensino, geral_emp AS quantidade_de_emprestimos FROM metricas
    UNION ALL
    SELECT 2 AS ordem, ''::text, NULL::bigint, NULL::bigint, NULL::bigint -- Linha separadora Bloco 1 -> Bloco 2
    UNION ALL
    SELECT 3 AS ordem, 'Total geral de exemplares por Bibliografia Básica :'::text, basica_ex_total, basica_ex_pe, basica_emp FROM metricas
    UNION ALL
    SELECT 4 AS ordem, 'Total geral de exemplares por Bibliografia Complementar :'::text, comp_ex_total, comp_ex_pe, comp_emp FROM metricas
    UNION ALL
    SELECT 5 AS ordem, 'Total geral de exemplares :'::text, geral_ex_total, geral_ex_pe, geral_emp FROM metricas
    UNION ALL
    SELECT 6 AS ordem, ''::text, NULL::bigint, NULL::bigint, NULL::bigint -- Linha separadora Bloco 2 -> Bloco 3
    UNION ALL
    SELECT 7 AS ordem, 'Total geral de títulos por Bibliografia Básica :'::text, basica_titulos, NULL::bigint, NULL::bigint FROM metricas
    UNION ALL
    SELECT 8 AS ordem, 'Total geral de títulos por Bibliografia Complementar :'::text, comp_titulos, NULL::bigint, NULL::bigint FROM metricas
    UNION ALL
    SELECT 9 AS ordem, 'Total geral de títulos :'::text, geral_titulos, NULL::bigint, NULL::bigint FROM metricas
)
SELECT 
    CASE WHEN lf.descricao = '' THEN '' ELSE ci.nome_biblioteca END AS nome_biblioteca,
    CASE WHEN lf.descricao = '' THEN '' ELSE ci.nome_curso END AS nome_curso,
    CASE WHEN lf.descricao = '' THEN '' ELSE ci.ano END AS ano,
    CASE WHEN lf.descricao = '' THEN '' ELSE ci.semestre END AS semestre,
    lf.descricao,
    lf.quantidade_total_de_exemplares,
    lf.quantidade_de_exemplares_por_plano_de_ensino,
    lf.quantidade_de_emprestimos
FROM linhas_finais lf
CROSS JOIN cabecalho_info ci
ORDER BY lf.ordem;
$$
LANGUAGE SQL
STABLE
PARALLEL SAFE;