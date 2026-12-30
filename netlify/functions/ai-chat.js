// netlify/functions/ai-chat.js
// Proxies MealMate AI chat to Cloudflare Workers AI.
// Requires Netlify env vars: CLOUDFLARE_ACCOUNT_ID, CLOUDFLARE_API_TOKEN.

// Workers AI response shape varies by model: result.response may be a
// string or a parsed object, and some models return OpenAI-style
// choices[]. Normalise all of those to text.
function extractAiText(data) {
    const result = data?.result ?? data;
    const choice = result?.choices?.[0] ?? data?.choices?.[0];
    const content = choice?.message?.content ?? choice?.text;
    if (typeof content === 'string' && content.trim()) return content;
    if (Array.isArray(content)) {
        const text = content.map(part => part?.text || '').join('');
        if (text.trim()) return text;
    }
    const response = result?.response;
    if (typeof response === 'string') return response;
    if (response && typeof response === 'object') return JSON.stringify(response);
    return '';
}

export const handler = async (event) => {
    if (event.httpMethod !== 'POST') {
        return { statusCode: 405, body: JSON.stringify({ error: 'Method Not Allowed' }) };
    }

    const { CLOUDFLARE_ACCOUNT_ID, CLOUDFLARE_API_TOKEN } = process.env;
    if (!CLOUDFLARE_ACCOUNT_ID || !CLOUDFLARE_API_TOKEN) {
        return {
            statusCode: 500,
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ error: 'Missing Cloudflare credentials in Netlify Environment Variables.' })
        };
    }

    try {
        const { message, history, language, dialect } = JSON.parse(event.body || '{}');
        if (!message || typeof message !== 'string') {
            return { statusCode: 400, headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ error: 'Message is required' }) };
        }

        let systemPrompt = 'You are MealMate AI, a helpful and slightly fun cooking assistant. You help users with recipes, ingredient substitutions, and meal planning. Keep your answers concise and helpful.';
        if (language && language !== 'en') systemPrompt += ` You MUST speak in the ${language} language.`;
        if (dialect) systemPrompt += ` You MUST use the ${dialect} dialect/accent.`;

        const safeHistory = (Array.isArray(history) ? history : [])
            .filter(m => m && typeof m.text === 'string' && m.text.trim())
            .slice(-20)
            .map(m => ({ role: m.role === 'ai' ? 'assistant' : 'user', content: m.text }));
        while (safeHistory.length && safeHistory[0].role === 'assistant') safeHistory.shift();

        const messages = [
            { role: 'system', content: systemPrompt },
            ...safeHistory,
            { role: 'user', content: message }
        ];

        // Single non-streaming call; standard Netlify Functions return
        // the full JSON reply ({ reply }) the frontend expects.
        const response = await fetch(`https://api.cloudflare.com/client/v4/accounts/${CLOUDFLARE_ACCOUNT_ID}/ai/run/@cf/meta/llama-3.1-8b-instruct-fp8-fast`, {
            method: 'POST',
            headers: {
                'Authorization': `Bearer ${CLOUDFLARE_API_TOKEN}`,
                'Content-Type': 'application/json'
            },
            body: JSON.stringify({ messages, stream: false, max_tokens: 512, temperature: 0.7 }),
            signal: AbortSignal.timeout(30000)
        });

        if (!response.ok) {
            const errBody = await response.text();
            console.error('Cloudflare API Error:', response.status, errBody);
            return {
                statusCode: 502,
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ error: `Cloudflare API returned ${response.status}` })
            };
        }

        const data = await response.json();
        const reply = extractAiText(data);
        console.log('ai-chat: cloudflare status', response.status,
            'result keys', Object.keys(data?.result || {}),
            'reply length', reply.length);
        if (!reply) {
            console.error('Cloudflare API empty response:', JSON.stringify(data).slice(0, 500));
            return {
                statusCode: 502,
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ error: 'AI returned an empty reply' })
            };
        }

        return {
            statusCode: 200,
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ reply })
        };
    } catch (error) {
        console.error('AI Proxy Error:', error);
        return {
            statusCode: 500,
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ error: error.message })
        };
    }
};
