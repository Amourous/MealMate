export const aiService = {
    /**
     * Sends a message to MealMate AI (powered by Cloudflare Workers AI).
     * Uses a Cloudflare Pages Function as a secure proxy to the AI binding.
     */
    chat: async (message, history = [], settings = {}, onChunk) => {
        try {
            const controller = new AbortController();
            const timeoutId = setTimeout(() => controller.abort(), 60000);

            const response = await fetch('/.netlify/functions/ai-chat', {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json',
                },
                body: JSON.stringify({
                    message: message,
                    history: history,
                    language: settings.language || 'en',
                    dialect: settings.dialect || ''
                }),
                signal: controller.signal
            });

            if (!response.ok) {
                const errorData = await response.json().catch(() => ({}));
                throw new Error(errorData.error || 'Failed to connect to the Cloud AI brain');
            }

            const data = await response.json();
            
            // To simulate streaming for the UI component (which expects onChunk):
            if (onChunk && data.reply) {
                onChunk(data.reply);
            }

            return { reply: data.reply || 'Error: Empty reply' };
        } catch (err) {
            console.error('Cloud AI Error:', err);
            if (err.name === 'AbortError') throw new Error('AI took too long to respond. Please try again.');
            throw err;
        } finally {
            clearTimeout(timeoutId);
        }
    }
};
